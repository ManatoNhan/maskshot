import CoreGraphics
import Foundation
import MaskShotCore

public struct Evaluation: Sendable {
    public var name: String
    public var title: String
    public var score: Score
    public var lines: Int
    public var ocrSeconds: Double
    /// LLM の最初の候補・全部が出るまで
    public var firstSeconds: Double?
    public var llmSeconds: Double?
    public var error: String?
}

public enum Evaluator {
    /// アプリと同じ流れで検出し、採点する。config が nil なら LLM を使わない
    public static func evaluate(_ name: String, image url: URL, fixture: Fixture, llm config: LLMConfig?,
                                pixelsPerPoint: CGFloat = 2) async throws -> Evaluation {
        guard let image = ImageExporter.loadImage(at: url) else { throw CocoaError(.fileReadCorruptFile) }
        let dictionary = MaskDictionary()
        let start = Date()
        let lines = try TextRecognizer.recognize(image, pixelsPerPoint: pixelsPerPoint)
        let rules = AutoMask.detect(in: lines, dictionary: dictionary)
        let ocr = Date().timeIntervalSince(start)

        let box = Box(known: rules)
        var llm: Double?, message: String?
        if let config {
            let input = LLMProtocol.inputLines(lines, known: rules)
            let began = Date()
            do {
                try await LLMClient.shared.classify(lines: input, hints: [], config: config) { items in
                    await box.add(items, lines: lines, dictionary: dictionary, began: began)
                }
            } catch { message = (error as? LLMError)?.message ?? "\(error)" }
            llm = Date().timeIntervalSince(began)
        }
        let findings = await box.known
        let layers = CandidateBuilder.build(findings: findings, lines: lines, imageSize: CGSize(width: image.width, height: image.height))
        return Evaluation(name: name, title: fixture.title, score: .evaluate(fixture, masks: layers.compactMap(\.candidate)),
                          lines: lines.count, ocrSeconds: ocr, firstSeconds: await box.first, llmSeconds: llm, error: message)
    }

    /// 行の分類器（Ollama 以外も差し込めるように）。見つかったものから順に onItems で返す
    public typealias Classifier = @Sendable (_ lines: [String], _ hints: [String],
                                             _ onItems: @escaping @Sendable ([LLMItem]) async -> Void) async throws -> Void

    public struct Detection: Sendable {
        /// 採用中の候補（アプリで確定したときに塗られるもの）
        public var candidates: [MaskCandidate]
        public var firstSeconds: Double?
        public var llmSeconds: Double?
        public var error: String?
    }

    /// OCR 済みの行から、アプリと同じ流れで候補を作る。classifier が nil なら LLM を使わない
    public static func detect(lines: [OCRLine], imageSize: CGSize, dictionary: MaskDictionary,
                              classifier: Classifier?) async -> Detection {
        let rules = AutoMask.detect(in: lines, dictionary: dictionary)
        let box = Box(known: rules)
        var llm: Double?, message: String?
        if let classifier {
            let input = LLMProtocol.inputLines(lines, known: rules)
            let began = Date()
            do {
                try await classifier(input, dictionary.hints) { items in
                    await box.add(items, lines: lines, dictionary: dictionary, began: began)
                }
            } catch { message = (error as? LLMError)?.message ?? "\(error)" }
            llm = Date().timeIntervalSince(began)
        }
        let layers = CandidateBuilder.build(findings: await box.known, lines: lines, imageSize: imageSize)
        return Detection(candidates: layers.compactMap(\.candidate).filter(\.isAdopted),
                         firstSeconds: await box.first, llmSeconds: llm, error: message)
    }

    private actor Box {
        var known: [Finding]
        var first: Double?
        init(known: [Finding]) { self.known = known }
        func add(_ items: [LLMItem], lines: [OCRLine], dictionary: MaskDictionary, began: Date) {
            for item in items {
                let new = AutoMask.findings(from: item, in: lines, known: known, dictionary: dictionary)
                if !new.isEmpty, first == nil { first = Date().timeIntervalSince(began) }
                known += new
            }
        }
    }
}
