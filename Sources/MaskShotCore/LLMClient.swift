import Foundation

public struct LLMConfig: Equatable, Sendable {
    public static let defaultEndpoint = "http://localhost:11434/v1"
    public static let defaultModel = "qwen3.6:27b"
    public static let defaultTimeout: Double = 20

    public var endpoint: String
    public var model: String
    /// この秒数のあいだ何も届かなければ打ち切る
    public var timeout: Double

    public init(endpoint: String = defaultEndpoint, model: String = defaultModel, timeout: Double = defaultTimeout) {
        self.endpoint = endpoint
        self.model = model
        self.timeout = timeout
    }

    public var chatURL: URL? {
        let trimmed = endpoint.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: trimmed), ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil else { return nil }
        return url.appendingPathComponent("chat/completions")
    }

    /// Ollama の独自 API（/api/tags・/api/pull）の場所。OpenAI 互換の /v1 を外したもの
    public var ollamaBaseURL: URL? {
        guard var url = chatURL?.deletingLastPathComponent().deletingLastPathComponent() else { return nil }
        if url.lastPathComponent == "v1" { url = url.deletingLastPathComponent() }
        return url
    }

    /// メモリの量に合うモデル。16GB の Mac では qwen3.6:27b（約 17GB）が載らない
    public static func recommendedModel(memoryBytes: UInt64) -> String {
        let gb = Double(memoryBytes) / 1_073_741_824
        if gb >= 30 { return defaultModel }
        if gb >= 12 { return "qwen3:8b" }
        return "qwen3:4b"
    }

    /// この Mac の初期値
    public static var recommendedModel: String { recommendedModel(memoryBytes: ProcessInfo.processInfo.physicalMemory) }

    /// この Mac の中だけで完結する送り先か
    public var isLocal: Bool {
        guard let host = chatURL?.host?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }
}

public enum LLMError: Error, Equatable {
    case invalidEndpoint
    case notRunning
    case timedOut
    case modelNotFound
    case http(Int)
    case badResponse

    public var message: String {
        switch self {
        case .invalidEndpoint: return "エンドポイントの URL が正しくありません"
        case .notRunning: return "Ollama に接続できません"
        case .timedOut: return "時間内に応答がありませんでした"
        case .modelNotFound: return "指定したモデルが見つかりません"
        case .http(let code): return "エラーが返りました（HTTP \(code)）"
        case .badResponse: return "応答を読み取れませんでした"
        }
    }
}

/// OpenAI 互換 API への問い合わせ。通信はこのクラスだけが行い、設定した送り先以外には送らない。
public final class LLMClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public static let shared = LLMClient()

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral // ディスクにキャッシュを残さない
        c.connectionProxyDictionary = [:] // プロキシを経由させない
        c.timeoutIntervalForResource = 300
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// 別の場所へのリダイレクトには従わない
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest) async -> URLRequest? { nil }

    private func request(_ config: LLMConfig, body: Data, timeout: Double) throws -> URLRequest {
        guard let url = config.chatURL else { throw LLMError.invalidEndpoint }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        return r
    }

    private let lock = NSLock()
    private var lastUse: (config: LLMConfig, date: Date)?
    /// Ollama がモデルをメモリに残す時間（初期値 5 分）より少し短くする
    private static let warmDuration: TimeInterval = 240

    private func markUsed(_ config: LLMConfig) { lock.withLock { lastUse = (config, Date()) } }

    func isWarm(_ config: LLMConfig, now: Date = Date()) -> Bool {
        lock.withLock {
            guard let lastUse, lastUse.config.endpoint == config.endpoint, lastUse.config.model == config.model else { return false }
            return now.timeIntervalSince(lastUse.date) < Self.warmDuration
        }
    }

    /// モデルと指示文を読み込ませておく。結果は見ない。
    /// 直近に使っていれば省く（先読みが終わるまで、本番の問い合わせが待たされるため）
    public func warmUp(_ config: LLMConfig) async {
        guard !isWarm(config) else { return }
        guard let body = try? LLMProtocol.warmUpBody(model: config.model),
              let r = try? request(config, body: body, timeout: 120) else { return }
        if let (_, response) = try? await session.data(for: r), (response as? HTTPURLResponse)?.statusCode == 200 {
            markUsed(config)
        }
    }

    /// 行を分類する。見つかったものから順に onItems で返す
    public func classify(lines: [String], hints: [String], config: LLMConfig,
                         onItems: @escaping @Sendable ([LLMItem]) async -> Void) async throws {
        for chunk in LLMProtocol.chunks(lines) {
            try Task.checkCancellation()
            let body = try LLMProtocol.requestBody(model: config.model, lines: chunk, hints: hints)
            let r = try request(config, body: body, timeout: max(1, config.timeout))
            do {
                try await stream(r, onItems: onItems)
                // 先読みを経ていない問い合わせでは指示文の全体が残らないので、先読み済みのときだけ延長する
                if isWarm(config) { markUsed(config) }
            } catch let error as URLError {
                switch error.code {
                case .cancelled: throw CancellationError()
                case .timedOut: throw LLMError.timedOut
                case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet: throw LLMError.notRunning
                default: throw LLMError.badResponse
                }
            }
        }
    }

    private struct Event: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable { var content: String? }
            var delta: Delta?
        }
        var choices: [Choice]?
    }

    private func stream(_ request: URLRequest, onItems: @Sendable ([LLMItem]) async -> Void) async throws {
        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw status == 404 ? LLMError.modelNotFound : LLMError.http(status) }
        var parser = LLMStreamParser()
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let event = try? JSONDecoder().decode(Event.self, from: Data(payload.utf8)) else { continue }
            let items = parser.feed(event.choices?.first?.delta?.content ?? "")
            if !items.isEmpty { await onItems(items) }
        }
        guard parser.isComplete else { throw LLMError.badResponse }
    }
}
