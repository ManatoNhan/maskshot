import CoreGraphics
import Foundation
import MaskShotCore
import MaskShotEvaluation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// 外部の画像セット（sample_images/dataset の形式）を解析し、採用候補の矩形を
/// `<out>/<実行名>/<画像ID>.json` に書き出す。採点は sample_images/scripts/score.py で行う。
///
///   maskshot-eval dataset --dataset sample_images/dataset --out sample_images/predictions \
///       [--model qwen3:8b ...] [--apple] [--no-llm] [--dictionary file] [--only ID]
enum DatasetRun {
    struct Classifier {
        var name: String
        var run: Evaluator.Classifier?
    }

    static func run(option: (String) -> String?, flag: (String) -> Bool) async throws {
        let root = URL(fileURLWithPath: option("--dataset") ?? "sample_images/dataset", isDirectory: true)
        let out = URL(fileURLWithPath: option("--out") ?? "sample_images/predictions", isDirectory: true)
        let endpoint = option("--endpoint") ?? LLMConfig.defaultEndpoint
        let dictionaryFile = option("--dictionary")
        var only: [String] = []
        while let o = option("--only") { only.append(o) }
        var models: [String] = []
        while let m = option("--model") { models.append(m) }

        var classifiers: [Classifier] = []
        if flag("--no-llm") { classifiers.append(Classifier(name: "rules", run: nil)) }
        for model in models {
            let config = LLMConfig(endpoint: endpoint, model: model, timeout: 120)
            classifiers.append(Classifier(name: model.replacingOccurrences(of: ":", with: "-")) { lines, hints, onItems in
                await LLMClient.shared.warmUp(config)
                try await LLMClient.shared.classify(lines: lines, hints: hints, config: config, onItems: onItems)
            })
        }
        if flag("--apple") {
            guard let apple = appleClassifier() else {
                print("Apple の端末内モデルは使えません（macOS 26 以降・Apple Intelligence が必要）")
                exit(1)
            }
            classifiers.append(apple)
        }
        guard !classifiers.isEmpty else { print("--model・--apple・--no-llm のどれかを指定してください"); exit(1) }

        var variants: [(name: String, dictionary: MaskDictionary)] = [("nodict", MaskDictionary())]
        if let dictionaryFile { variants.append(("dict", try loadSampleDictionary(URL(fileURLWithPath: dictionaryFile)))) }

        // OCR は全部の実行で共通なので、先に 1 回だけ行う
        struct Manifest: Decodable { var id: String; var scale: Double }
        let manifest = try JSONDecoder().decode([Manifest].self, from: Data(contentsOf: root.appendingPathComponent("manifest.json")))
        var images: [(id: String, size: CGSize, lines: [OCRLine], ocr: Double)] = []
        for entry in manifest where only.isEmpty || only.contains(entry.id) {
            let url = root.appendingPathComponent("images/\(entry.id).png")
            guard let image = ImageExporter.loadImage(at: url) else { print("読めません: \(entry.id)"); continue }
            let start = Date()
            let lines = try TextRecognizer.recognize(image, pixelsPerPoint: entry.scale)
            let seconds = Date().timeIntervalSince(start)
            images.append((entry.id, CGSize(width: image.width, height: image.height), lines, seconds))
            print("OCR \(entry.id)  \(lines.count) 行  \(String(format: "%.1f", seconds))秒")
        }

        for classifier in classifiers {
            for variant in variants {
                let runName = "\(classifier.name)_\(variant.name)"
                let dir = out.appendingPathComponent(runName, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                print("\n=== \(runName) ===")
                var timing: [[String: Any]] = []
                for image in images {
                    let d = await Evaluator.detect(lines: image.lines, imageSize: image.size, dictionary: variant.dictionary,
                                                   classifier: classifier.run)
                    let masks: [[String: Any]] = d.candidates.map {
                        ["box": [$0.rect.minX, $0.rect.minY, $0.rect.width, $0.rect.height].map { Double($0) },
                         "category": $0.category.rawValue, "confidence": $0.confidence.rawValue, "source": $0.source.rawValue]
                    }
                    try JSONSerialization.data(withJSONObject: ["masks": masks], options: [.prettyPrinted, .sortedKeys])
                        .write(to: dir.appendingPathComponent("\(image.id).json"))
                    var t: [String: Any] = ["id": image.id, "lines": image.lines.count, "ocr": image.ocr, "masks": masks.count]
                    if let s = d.llmSeconds { t["llm"] = s }
                    if let s = d.firstSeconds { t["first"] = s }
                    if let e = d.error { t["error"] = e }
                    timing.append(t)
                    print("\(image.id)  候補 \(masks.count)" + (d.llmSeconds.map { String(format: "  LLM %.1f秒", $0) } ?? "")
                        + (d.error.map { "  ⚠️ \($0)" } ?? ""))
                }
                try JSONSerialization.data(withJSONObject: timing, options: [.prettyPrinted, .sortedKeys])
                    .write(to: out.appendingPathComponent("\(runName).timing.json"))
            }
        }
    }

    /// dictionary_sample.json（value・type・category・aliases）を MaskShot の辞書にする
    static func loadSampleDictionary(_ url: URL) throws -> MaskDictionary {
        struct Sample: Decodable {
            struct Entry: Decodable { var value: String; var type: String?; var category: String?; var aliases: [String]? }
            var always_mask: [Entry]
            var never_mask: [Entry]
        }
        let s = try JSONDecoder().decode(Sample.self, from: Data(contentsOf: url))
        func entry(_ e: Sample.Entry) -> MaskDictionary.Entry {
            MaskDictionary.Entry(text: e.value, aliases: e.aliases ?? [], isRegex: e.type == "regex",
                                 category: e.category.flatMap(CandidateCategory.init(rawValue:)) ?? .custom)
        }
        return MaskDictionary(alwaysMask: s.always_mask.map(entry), neverMask: s.never_mask.map(entry))
    }

    static func appleClassifier() -> Classifier? {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), SystemLanguageModel.default.isAvailable {
            return Classifier(name: "apple") { lines, hints, onItems in try await AppleClassifier.classify(lines, hints, onItems) }
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
/// Apple の端末内モデル（Foundation Models）で、Ollama と同じ指示文・同じ形の JSON を返させる
@available(macOS 26, *)
enum AppleClassifier {
    /// 文脈は 8,192 トークン。指示文・出力の分を残して、1 回に送る行を減らす
    static let linesPerRequest = 40

    static let schema: GenerationSchema = {
        let list = DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self))
        func props() -> [DynamicGenerationSchema.Property] {
            ["person", "organization", "address"].map { .init(name: $0, schema: list) }
        }
        let uncertain = DynamicGenerationSchema(name: "Uncertain", properties: props())
        let root = DynamicGenerationSchema(name: "Findings", properties: props() + [.init(name: "uncertain", schema: uncertain)])
        return try! GenerationSchema(root: root, dependencies: [])
    }()

    static func classify(_ lines: [String], _ hints: [String],
                         _ onItems: @escaping @Sendable ([LLMItem]) async -> Void) async throws {
        var failures: [String] = []
        for start in stride(from: 0, to: lines.count, by: linesPerRequest) {
            var prompt = lines[start..<min(start + linesPerRequest, lines.count)].joined(separator: "\n")
            if !hints.isEmpty { prompt += "\n\n（参考：次の語は機微情報として登録済み。似た表記も探す：" + hints.joined(separator: "、") + "）" }
            let session = LanguageModelSession(instructions: LLMProtocol.systemPrompt)
            do {
                let r = try await session.respond(to: prompt, schema: schema,
                                                  options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 2000))
                var parser = LLMStreamParser()
                let items = parser.feed(r.content.jsonString)
                if !items.isEmpty { await onItems(items) }
            } catch {
                // 1 回分が断られても、残りの行は続ける
                failures.append(String(describing: error).components(separatedBy: "(").first ?? "error")
            }
        }
        if !failures.isEmpty { throw AppleError(message: "\(failures.count) 回失敗: " + Set(failures).sorted().joined(separator: "・")) }
    }

    struct AppleError: Error, CustomStringConvertible { var message: String; var description: String { message } }
}
#endif
