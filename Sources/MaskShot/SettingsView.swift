import AppKit
import MaskShotCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var hotKeyStatus: HotKeyStatus
    @ObservedObject var loginItem = LoginItem.shared

    var body: some View {
        Form {
            Section("ショートカット") {
                ForEach(CaptureMode.allCases, id: \.self) { mode in
                    shortcutRow(mode)
                }
                Text("⌘・⌥・⌃ のいずれかを含む組み合わせにしてください。Esc で記録を取り消せます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("保存") {
                Picker("保存先", selection: $settings.saveMode) {
                    ForEach(SaveMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                if settings.saveMode == .defaultFolder {
                    LabeledContent("既定フォルダ") {
                        HStack {
                            Text(settings.saveFolderPath.isEmpty ? "未選択" : abbreviated(settings.saveFolderPath))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(settings.saveFolderPath.isEmpty ? .red : .primary)
                            Button("選択…") { chooseFolder($settings.saveFolderPath) }
                        }
                    }
                    if settings.saveFolderPath.isEmpty {
                        Text("フォルダが未選択のあいだは、毎回保存ダイアログを出します。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                TextField("ファイル名テンプレート", text: $settings.fileNameTemplate)
                Text("例: \(exampleFileName)　（書式は yyyy・MM・dd・HH・mm・ss など。固定の文字は 'shot' のように ' で囲む）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("出力形式", selection: $settings.outputFormat) {
                    ForEach(OutputFormat.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                Picker("確定時の動作", selection: $settings.postAction) {
                    ForEach(PostAction.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
            }

            Section("原本（マスク前の画像）") {
                Toggle("確定したとき、原本も残す", isOn: $settings.keepsOriginal)
                if settings.keepsOriginal {
                    LabeledContent("保存フォルダ") {
                        HStack {
                            Text(settings.originalFolderPath.isEmpty ? "未選択" : abbreviated(settings.originalFolderPath))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(settings.originalFolderPath.isEmpty ? .red : .primary)
                            Button("選択…") { chooseFolder($settings.originalFolderPath) }
                        }
                    }
                    if let folder = settings.originalFolderURL {
                        if OriginalKeeper.mayBeSynced(folder) {
                            Text("⚠️ iCloud などで Mac の外に同期される可能性がある場所です。原本には機微情報がそのまま写っています。")
                                .font(.callout.bold()).foregroundStyle(.red)
                        } else {
                            Text("⚠️ 原本には機微情報がそのまま写っています。不要になったら手で削除してください。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text("フォルダを選ぶまで、原本は残しません。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section("起動") {
                Toggle("ログイン時に起動する", isOn: Binding(get: { loginItem.isOn }, set: { loginItem.set($0) }))
                if loginItem.status == .requiresApproval {
                    HStack {
                        Text("システム設定の「ログイン項目」で許可してください。").font(.caption).foregroundStyle(.red)
                        Button("開く") { SMAppService.openSystemSettingsLoginItems() }
                    }
                } else if loginItem.failed {
                    Text("変更できませんでした。アプリを「アプリケーション」フォルダに入れてから試してください。")
                        .font(.caption).foregroundStyle(.red)
                }
            }

            Section("自動マスク") {
                Toggle("自動でマスク候補を出す", isOn: $settings.autoMask)
                if settings.autoMask {
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                              alignment: .leading, spacing: 6) {
                        ForEach(CandidateCategory.allCases, id: \.self) { category in
                            Toggle(category.displayName, isOn: categoryBinding(category)).toggleStyle(.checkbox)
                        }
                    }
                }
                LabeledContent("辞書（常に隠す・隠さない）") {
                    Button("編集…") { DictionaryWindowController.shared.present() }
                }
            }

            Section("LLM 判定（人名・社名・住所）") {
                Toggle("LLM で判定する", isOn: $settings.llmEnabled)
                if settings.llmEnabled {
                    Picker("使うもの", selection: $settings.llmBackend) {
                        ForEach(LLMBackend.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                }
                if settings.llmEnabled && settings.llmBackend == .apple {
                    if let reason = AppleLLM.unavailableReason {
                        Text("⚠️ \(reason)。使えないあいだは、規則と辞書だけで検出します。")
                            .font(.caption).foregroundStyle(.orange)
                    } else {
                        Text("Mac の中で動きます。画面の文字を外に送りません。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if settings.llmEnabled && settings.llmBackend == .ollama {
                    TextField("エンドポイント", text: $settings.llmEndpoint)
                    if settings.llmConfig.chatURL == nil {
                        Text("URL の形が正しくありません。").font(.caption).foregroundStyle(.red)
                    } else if !settings.llmConfig.isLocal {
                        Text("⚠️ この Mac 以外に、画面の文字（機微情報を含む）を送る設定です。")
                            .font(.callout.bold()).foregroundStyle(.red)
                    }
                    TextField("モデル", text: $settings.llmModel)
                    TextField("タイムアウト（秒）", value: $settings.llmTimeout, format: .number)
                    Text("この秒数のあいだ応答が届かなければ打ち切り、正規表現と辞書の結果だけで続けます。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("初期値に戻す") {
                        settings.llmEndpoint = LLMConfig.defaultEndpoint
                        settings.llmModel = LLMConfig.recommendedModel
                        settings.llmTimeout = LLMConfig.defaultTimeout
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 700)
    }

    private func categoryBinding(_ category: CandidateCategory) -> Binding<Bool> {
        Binding(
            get: { !settings.disabledCategories.contains(category) },
            set: { on in
                if on { settings.disabledCategories.remove(category) } else { settings.disabledCategories.insert(category) }
            })
    }

    private func shortcutRow(_ mode: CaptureMode) -> some View {
        LabeledContent(mode.displayName) {
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    ShortcutRecorderView(shortcut: settings.shortcut(for: mode)) { newValue in
                        settings.setShortcut(newValue, for: mode)
                    }
                    Button("初期値") { settings.resetShortcut(for: mode) }
                    Button("なし") { settings.setShortcut(nil, for: mode) }
                }
                if hotKeyStatus.failedModes.contains(mode) {
                    Text("登録できませんでした。他のアプリと重複している可能性があります。")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private var exampleFileName: String {
        FileNameTemplate(settings.fileNameTemplate).fileName(for: Date(), format: settings.outputFormat)
    }

    private func abbreviated(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }

    private func chooseFolder(_ path: Binding<String>) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "選択"
        if !path.wrappedValue.isEmpty { panel.directoryURL = URL(fileURLWithPath: path.wrappedValue, isDirectory: true) }
        if panel.runModal() == .OK, let url = panel.url {
            path.wrappedValue = url.path
        }
    }
}

final class SettingsWindowController: NSWindowController {
    convenience init(settings: AppSettings, hotKeyStatus: HotKeyStatus) {
        let hosting = NSHostingController(rootView: SettingsView(settings: settings, hotKeyStatus: hotKeyStatus))
        hosting.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: hosting)
        window.title = "MaskShot 設定"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        self.init(window: window)
    }

    func present() {
        LoginItem.shared.refresh()
        NSApp.activate(ignoringOtherApps: true)
        if window?.isVisible != true { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }
}
