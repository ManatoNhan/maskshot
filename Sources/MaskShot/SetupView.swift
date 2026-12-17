import AppKit
import Combine
import MaskShotCore
import SwiftUI

/// 初回起動時と、メニューの「セットアップの確認…」で出す画面。
/// 画面収録の許可・Ollama・モデルを確かめ、足りないものを案内する（社内で配ったときの問い合わせを減らすため）。
@MainActor
final class SetupModel: ObservableObject {
    enum OllamaState: Equatable {
        case checking
        case notRunning
        /// この Mac 以外の送り先なので確かめない
        case remote
        case running(models: [String])
    }

    enum PullState: Equatable {
        case idle
        case pulling(status: String, fraction: Double?)
        case failed(String)
        case done
    }

    @Published var screenCapture = PermissionGuide.hasScreenCaptureAccess
    @Published var ollama: OllamaState = .checking
    @Published var pull: PullState = .idle

    let settings: AppSettings
    let memoryGB: Int
    let recommended: String
    private var pullTask: Task<Void, Never>?

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:]
        return URLSession(configuration: c)
    }()

    init(settings: AppSettings) {
        self.settings = settings
        var bytes = ProcessInfo.processInfo.physicalMemory
        #if DEBUG
        // 開発用：メモリの少ない Mac での表示を確かめる
        if let gb = ProcessInfo.processInfo.environment["MASKSHOT_DEBUG_MEMORY_GB"].flatMap(UInt64.init) { bytes = gb << 30 }
        #endif
        memoryGB = Int((Double(bytes) / 1_073_741_824).rounded())
        recommended = LLMConfig.recommendedModel(memoryBytes: bytes)
    }

    /// モデルのおおよその大きさ（ダウンロードとメモリ）
    static func approximateSize(of model: String) -> String? {
        switch model {
        case "qwen3.6:27b": return "約 17 GB"
        case "qwen3:8b": return "約 5 GB"
        case "qwen3:4b": return "約 2.5 GB"
        default: return nil
        }
    }

    var isModelInstalled: Bool {
        guard case .running(let models) = ollama else { return false }
        let name = settings.llmModel.trimmingCharacters(in: .whitespaces)
        return models.contains { $0 == name || $0 == name + ":latest" }
    }

    func refresh() {
        screenCapture = PermissionGuide.hasScreenCaptureAccess
        let config = settings.llmConfig
        guard config.isLocal, let base = config.ollamaBaseURL else {
            ollama = .remote
            return
        }
        ollama = .checking
        Task {
            var request = URLRequest(url: base.appendingPathComponent("api/tags"), timeoutInterval: 3)
            request.httpMethod = "GET"
            do {
                let (data, response) = try await session.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                struct Tags: Decodable { struct Model: Decodable { let name: String }; let models: [Model] }
                let tags = try JSONDecoder().decode(Tags.self, from: data)
                ollama = .running(models: tags.models.map(\.name).sorted())
            } catch {
                ollama = .notRunning
            }
        }
    }

    /// Ollama にモデルをダウンロードさせる（送るのはモデル名だけ）
    func pullModel() {
        let config = settings.llmConfig
        guard config.isLocal, let base = config.ollamaBaseURL else { return }
        let model = settings.llmModel.trimmingCharacters(in: .whitespaces)
        pull = .pulling(status: "準備しています…", fraction: nil)
        pullTask = Task {
            var request = URLRequest(url: base.appendingPathComponent("api/pull"), timeoutInterval: 60)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["model": model, "stream": true])
            struct Progress: Decodable { let status: String?; let total: Double?; let completed: Double?; let error: String? }
            do {
                let (bytes, response) = try await session.bytes(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                for try await line in bytes.lines {
                    guard let p = try? JSONDecoder().decode(Progress.self, from: Data(line.utf8)) else { continue }
                    if let error = p.error {
                        pull = .failed(error.contains("not found") || error.contains("does not exist")
                                       ? "このモデル名は見つかりませんでした。" : "ダウンロードできませんでした。インターネットにつながっているか確認してください。")
                        return
                    }
                    if p.status == "success" { break }
                    let fraction = p.total.flatMap { t in t > 0 ? (p.completed ?? 0) / t : nil }
                    pull = .pulling(status: Self.describe(p.status), fraction: fraction)
                }
                pull = .done
                refresh()
            } catch {
                if Task.isCancelled { pull = .idle } else { pull = .failed("ダウンロードできませんでした。Ollama が動いているか確認してください。") }
            }
        }
    }

    func cancelPull() {
        pullTask?.cancel()
        pullTask = nil
        pull = .idle
    }

    private static func describe(_ status: String?) -> String {
        guard let status else { return "ダウンロードしています…" }
        if status.hasPrefix("pulling manifest") { return "準備しています…" }
        if status.hasPrefix("pulling") || status.hasPrefix("downloading") { return "ダウンロードしています…" }
        if status.hasPrefix("verifying") { return "確認しています…" }
        if status.hasPrefix("writing") { return "書き込んでいます…" }
        return "処理しています…"
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Text("MaskShot を使うのに必要なものを確かめます。足りないものだけ、案内に沿って準備してください。")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("1. 画面収録の許可") {
                if model.screenCapture {
                    status(true, "許可されています")
                } else {
                    status(false, "まだ許可されていません（撮影に必要です）")
                    Button("許可の手順を見る") { PermissionGuide.showGuide() }
                }
            }

            Section("2. 人名・社名・住所の判定（ローカル LLM）") {
                if !settings.llmEnabled || !settings.autoMask {
                    Text("設定で LLM 判定が OFF になっています。メールアドレスや電話番号などは、LLM なしでも検出します。")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    LabeledContent("この Mac のメモリ") {
                        Text("\(model.memoryGB) GB　おすすめのモデル：\(model.recommended)")
                    }
                    ollamaRows
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 520)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("もう一度確かめる") { model.refresh() }
                Spacer()
                Button("閉じる") { NSApp.keyWindow?.close() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
    }

    @ViewBuilder private var ollamaRows: some View {
        switch model.ollama {
        case .checking:
            HStack { ProgressView().controlSize(.small); Text("Ollama を確かめています…") }
        case .remote:
            Text("送り先がこの Mac 以外に設定されているため、ここでは確かめません。")
                .font(.callout).foregroundStyle(.secondary)
        case .notRunning:
            status(false, "Ollama に接続できません")
            Text("Ollama をインストールして起動してください。インストール後はメニューバーに Ollama のアイコンが出ます。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Ollama のダウンロードページを開く") {
                NSWorkspace.shared.open(URL(string: "https://ollama.com/download")!)
            }
        case .running:
            status(true, "Ollama が動いています")
            modelRows
        }
    }

    @ViewBuilder private var modelRows: some View {
        LabeledContent("使うモデル") {
            HStack {
                Text(settings.llmModel)
                if settings.llmModel != model.recommended {
                    Button("おすすめ（\(model.recommended)）にする") {
                        settings.llmModel = model.recommended
                        model.pull = .idle
                    }
                }
            }
        }
        if settings.llmModel == LLMConfig.defaultModel && model.memoryGB < 30 {
            Text("⚠️ このモデルは約 17 GB のメモリを使います。\(model.memoryGB) GB の Mac では動かないか、とても遅くなります。")
                .font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        if model.isModelInstalled {
            status(true, "モデルはダウンロード済みです")
        } else {
            switch model.pull {
            case .idle, .failed:
                status(false, "モデルがまだありません")
                if case .failed(let message) = model.pull {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
                Button("ダウンロードする" + (SetupModel.approximateSize(of: settings.llmModel).map { "（\($0)）" } ?? "")) {
                    model.pullModel()
                }
            case .pulling(let status, let fraction):
                VStack(alignment: .leading, spacing: 4) {
                    if let fraction {
                        ProgressView(value: fraction) { Text(status).font(.caption) }
                    } else {
                        HStack { ProgressView().controlSize(.small); Text(status).font(.caption) }
                    }
                    Button("中止") { model.cancelPull() }
                }
            case .done:
                status(true, "ダウンロードしました")
            }
        }
    }

    private func status(_ ok: Bool, _ text: String) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundStyle(ok ? Color.green : Color.orange)
    }
}

final class SetupWindowController: NSWindowController {
    private let model: SetupModel

    @MainActor
    init(settings: AppSettings) {
        model = SetupModel(settings: settings)
        let hosting = NSHostingController(rootView: SetupView(model: model, settings: settings))
        hosting.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: hosting)
        window.title = "MaskShot セットアップの確認"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @MainActor
    func present() {
        model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        if window?.isVisible != true { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }
}
