import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// LLM 判定に使うもの
public enum LLMBackend: String, CaseIterable, Codable, Sendable {
    /// Ollama などの OpenAI 互換 API
    case ollama
    /// Apple の端末内モデル（Foundation Models）。インストール不要だが、macOS 26 以降・Apple Intelligence が必要
    case apple

    public var displayName: String {
        switch self {
        case .ollama: return "Ollama（ローカル LLM）"
        case .apple: return "Apple Intelligence（端末内）"
        }
    }
}

/// Apple の端末内モデルで、Ollama と同じ指示文・同じ形の JSON を返させる。
/// 通信はしない（モデルは Mac の中で動く）。
public enum AppleLLM {
    /// 使えない理由。nil なら使える
    public static var unavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible): return "この Mac は Apple Intelligence に対応していません"
            case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence がオフになっています（システム設定で オンにできます）"
            case .unavailable(.modelNotReady): return "Apple Intelligence のモデルを準備中です。しばらくしてから試してください"
            case .unavailable: return "Apple Intelligence を使えません"
            }
        }
        return "macOS 26 以降が必要です"
        #else
        return "このビルドは Apple Intelligence に対応していません"
        #endif
    }

    public static var isAvailable: Bool { unavailableReason == nil }

    /// 文脈は 8,192 トークン。指示文と出力の分を残して、1 回に送る行を減らす
    public static let linesPerRequest = 40

    public struct Failure: Error, Sendable {
        public var message: String
    }

    /// 指示文を先に読み込ませておく
    public static func warmUp() {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), isAvailable {
            LanguageModelSession(instructions: LLMProtocol.systemPrompt).prewarm()
        }
        #endif
    }

    /// 行を分類する。見つかったものから順に onItems で返す。1 回分が失敗しても残りは続け、最後にまとめて知らせる
    public static func classify(lines: [String], hints: [String],
                                onItems: @escaping @Sendable ([LLMItem]) async -> Void) async throws {
        #if canImport(FoundationModels)
        guard #available(macOS 26, *) else { throw Failure(message: unavailableReason ?? "使えません") }
        if let reason = unavailableReason { throw Failure(message: reason) }
        var failures = 0
        var refused = false
        for chunk in LLMProtocol.chunks(lines, size: linesPerRequest) {
            try Task.checkCancellation()
            var prompt = chunk.joined(separator: "\n")
            if !hints.isEmpty { prompt += "\n\n（参考：次の語は機微情報として登録済み。似た表記も探す：" + hints.joined(separator: "、") + "）" }
            let session = LanguageModelSession(instructions: LLMProtocol.systemPrompt)
            do {
                let response = try await session.respond(
                    to: prompt, schema: schema, options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 2000))
                var parser = LLMStreamParser()
                let items = parser.feed(response.content.jsonString)
                if !items.isEmpty { await onItems(items) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures += 1
                if case LanguageModelSession.GenerationError.guardrailViolation = error { refused = true }
            }
        }
        if failures > 0 {
            throw Failure(message: refused ? "一部の行で、Apple Intelligence が応答を断りました"
                                           : "一部の行で、Apple Intelligence から応答がありませんでした")
        }
        #else
        throw Failure(message: unavailableReason ?? "使えません")
        #endif
    }

    #if canImport(FoundationModels)
    @available(macOS 26, *)
    private static let schema: GenerationSchema = {
        let list = DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self))
        func props() -> [DynamicGenerationSchema.Property] {
            LLMProtocol.categories.map { .init(name: $0.0, schema: list) }
        }
        let uncertain = DynamicGenerationSchema(name: "Uncertain", properties: props())
        let root = DynamicGenerationSchema(name: "Findings", properties: props() + [.init(name: "uncertain", schema: uncertain)])
        return try! GenerationSchema(root: root, dependencies: [])
    }()
    #endif
}
