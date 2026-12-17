import Combine
import Foundation
import MaskShotCore

/// UserDefaults に保存する設定。
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults: UserDefaults

    private enum Key {
        static let saveMode = "saveMode"
        static let saveFolderPath = "saveFolderPath"
        static let fileNameTemplate = "fileNameTemplate"
        static let outputFormat = "outputFormat"
        static let postAction = "postAction"
        static let lastSaveDirectory = "lastSaveDirectory"
        static let didShowPermissionGuide = "didShowPermissionGuide"
        static let keepsOriginal = "keepsOriginal"
        static let originalFolderPath = "originalFolderPath"
        static let autoMask = "autoMask"
        static let disabledCategories = "disabledCategories"
        static let llmEnabled = "llmEnabled"
        static let llmBackend = "llmBackend"
        static let llmEndpoint = "llmEndpoint"
        static let llmModel = "llmModel"
        static let llmTimeout = "llmTimeout"
        static let labelsMasks = "labelsMasks"
        static let sharedDictionaryPath = "sharedDictionaryPath"
        static let lastRegion = "lastRegion"
        static let didShowSetup = "didShowSetup"
        static func shortcut(_ mode: CaptureMode) -> String { "shortcut.\(mode.rawValue)" }
    }

    @Published var saveMode: SaveMode { didSet { defaults.set(saveMode.rawValue, forKey: Key.saveMode) } }
    @Published var saveFolderPath: String { didSet { defaults.set(saveFolderPath, forKey: Key.saveFolderPath) } }
    @Published var fileNameTemplate: String { didSet { defaults.set(fileNameTemplate, forKey: Key.fileNameTemplate) } }
    @Published var outputFormat: OutputFormat { didSet { defaults.set(outputFormat.rawValue, forKey: Key.outputFormat) } }
    @Published var postAction: PostAction { didSet { defaults.set(postAction.rawValue, forKey: Key.postAction) } }
    // 原本（マスク前の画像）の保持
    @Published var keepsOriginal: Bool { didSet { defaults.set(keepsOriginal, forKey: Key.keepsOriginal) } }
    @Published var originalFolderPath: String { didSet { defaults.set(originalFolderPath, forKey: Key.originalFolderPath) } }
    // 自動マスク
    @Published var autoMask: Bool { didSet { defaults.set(autoMask, forKey: Key.autoMask) } }
    @Published var disabledCategories: Set<CandidateCategory> {
        didSet { defaults.set(disabledCategories.map(\.rawValue).sorted(), forKey: Key.disabledCategories) }
    }
    @Published var llmEnabled: Bool { didSet { defaults.set(llmEnabled, forKey: Key.llmEnabled) } }
    /// LLM 判定に使うもの。未設定なら起動時に決める（Ollama が動いていれば Ollama、なければ Apple Intelligence）
    @Published var llmBackend: LLMBackend { didSet { defaults.set(llmBackend.rawValue, forKey: Key.llmBackend) } }
    var hasChosenLLMBackend: Bool { defaults.string(forKey: Key.llmBackend) != nil }
    @Published var llmEndpoint: String { didSet { defaults.set(llmEndpoint, forKey: Key.llmEndpoint) } }
    @Published var llmModel: String { didSet { defaults.set(llmModel, forKey: Key.llmModel) } }
    @Published var llmTimeout: Double { didSet { defaults.set(llmTimeout, forKey: Key.llmTimeout) } }
    /// 塗りつぶしに「人名A」のように種類を書く
    @Published var labelsMasks: Bool { didSet { defaults.set(labelsMasks, forKey: Key.labelsMasks) } }
    /// 社内で共有する辞書（読むだけ。空なら使わない）
    @Published var sharedDictionaryPath: String {
        didSet { defaults.set(sharedDictionaryPath, forKey: Key.sharedDictionaryPath) }
    }

    /// 「前回の範囲で撮影」の範囲（CGEvent と同じ座標：メインディスプレイの左上が原点・ポイント）
    var lastRegion: CGRect? {
        get {
            guard let parts = defaults.array(forKey: Key.lastRegion) as? [Double], parts.count == 4 else { return nil }
            return CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
        }
        set {
            if let r = newValue {
                defaults.set([r.minX, r.minY, r.width, r.height].map(Double.init), forKey: Key.lastRegion)
            } else {
                defaults.removeObject(forKey: Key.lastRegion)
            }
        }
    }

    var didShowSetup: Bool {
        get { defaults.bool(forKey: Key.didShowSetup) }
        set { defaults.set(newValue, forKey: Key.didShowSetup) }
    }

    var sharedDictionaryURL: URL? {
        sharedDictionaryPath.isEmpty ? nil : URL(fileURLWithPath: sharedDictionaryPath)
    }

    var enabledCategories: Set<CandidateCategory> { Set(CandidateCategory.allCases).subtracting(disabledCategories) }
    /// 画面の文字をこの Mac の外に送る設定か（Apple Intelligence は端末内なので送らない）
    var sendsOutside: Bool { llmBackend == .ollama && !llmConfig.isLocal }
    var llmConfig: LLMConfig { LLMConfig(endpoint: llmEndpoint, model: llmModel, timeout: llmTimeout) }
    /// LLM が受け持つカテゴリが 1 つでも有効なときだけ問い合わせる
    var usesLLM: Bool {
        autoMask && llmEnabled && !enabledCategories.isDisjoint(with: [.person, .organization, .address])
    }

    @Published private(set) var shortcuts: [CaptureMode: Shortcut?]

    var lastSaveDirectory: URL? {
        get { defaults.string(forKey: Key.lastSaveDirectory).map { URL(fileURLWithPath: $0, isDirectory: true) } }
        set { defaults.set(newValue?.path, forKey: Key.lastSaveDirectory) }
    }

    var didShowPermissionGuide: Bool {
        get { defaults.bool(forKey: Key.didShowPermissionGuide) }
        set { defaults.set(newValue, forKey: Key.didShowPermissionGuide) }
    }

    var saveFolderURL: URL? {
        saveFolderPath.isEmpty ? nil : URL(fileURLWithPath: saveFolderPath, isDirectory: true)
    }

    var originalFolderURL: URL? {
        originalFolderPath.isEmpty ? nil : URL(fileURLWithPath: originalFolderPath, isDirectory: true)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saveMode = defaults.string(forKey: Key.saveMode).flatMap(SaveMode.init(rawValue:)) ?? .ask
        saveFolderPath = defaults.string(forKey: Key.saveFolderPath) ?? ""
        fileNameTemplate = defaults.string(forKey: Key.fileNameTemplate) ?? FileNameTemplate.defaultPattern
        outputFormat = defaults.string(forKey: Key.outputFormat).flatMap(OutputFormat.init(rawValue:)) ?? .png
        postAction = defaults.string(forKey: Key.postAction).flatMap(PostAction.init(rawValue:)) ?? .copyAndSave

        keepsOriginal = defaults.bool(forKey: Key.keepsOriginal)
        originalFolderPath = defaults.string(forKey: Key.originalFolderPath) ?? ""
        autoMask = defaults.object(forKey: Key.autoMask) as? Bool ?? true
        disabledCategories = Set((defaults.stringArray(forKey: Key.disabledCategories) ?? [])
            .compactMap(CandidateCategory.init(rawValue:)))
        llmEnabled = defaults.object(forKey: Key.llmEnabled) as? Bool ?? true
        llmBackend = defaults.string(forKey: Key.llmBackend).flatMap(LLMBackend.init(rawValue:)) ?? .ollama
        llmEndpoint = defaults.string(forKey: Key.llmEndpoint) ?? LLMConfig.defaultEndpoint
        // 未設定なら、この Mac のメモリに合うモデル（16GB なら qwen3:8b）
        llmModel = defaults.string(forKey: Key.llmModel) ?? LLMConfig.recommendedModel
        llmTimeout = defaults.object(forKey: Key.llmTimeout) as? Double ?? LLMConfig.defaultTimeout
        labelsMasks = defaults.bool(forKey: Key.labelsMasks)
        sharedDictionaryPath = defaults.string(forKey: Key.sharedDictionaryPath) ?? ""

        var loaded: [CaptureMode: Shortcut?] = [:]
        for mode in CaptureMode.allCases {
            if let data = defaults.data(forKey: Key.shortcut(mode)) {
                // 空データ = ユーザーが「なし」にした
                loaded[mode] = data.isEmpty ? .some(nil) : .some(try? JSONDecoder().decode(Shortcut.self, from: data))
            } else {
                loaded[mode] = .some(Shortcut.defaultShortcut(for: mode))
            }
        }
        shortcuts = loaded
    }

    func shortcut(for mode: CaptureMode) -> Shortcut? {
        shortcuts[mode] ?? nil
    }

    func setShortcut(_ shortcut: Shortcut?, for mode: CaptureMode) {
        shortcuts[mode] = .some(shortcut)
        let data = shortcut.flatMap { try? JSONEncoder().encode($0) } ?? Data()
        defaults.set(data, forKey: Key.shortcut(mode))
    }

    func resetShortcut(for mode: CaptureMode) {
        setShortcut(Shortcut.defaultShortcut(for: mode), for: mode)
    }
}
