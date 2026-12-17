import AppKit
import MaskShotCore
import SwiftUI
import UniformTypeIdentifiers

struct DictionaryView: View {
    @ObservedObject var store: DictionaryStore
    @ObservedObject var settings: AppSettings = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let message = store.errorMessage {
                Text("⚠️ \(message)").font(.callout).foregroundStyle(.red)
            }
            section("常に隠す", note: "取引先名・担当者名・案件名など。大文字と小文字、全角と半角、空白の違いは無視します。",
                    list: \.alwaysMask, showsDetail: true)
            section("隠さない", note: "自分の名前や画面のラベルなど。検出した文字列の全体が一致したときだけ、候補から外します。",
                    list: \.neverMask, showsDetail: false)
            sharedSection
            HStack {
                Button("読み込み…", action: importJSON)
                Button("書き出し…", action: exportJSON)
                Spacer()
                Text("変更はすぐに保存され、次の撮影から使われます。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(minWidth: 680, minHeight: 600)
    }

    /// 社内で共有する辞書：共有フォルダの JSON を読むだけ（このアプリからは書き換えない）
    private var sharedSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("共有の辞書（社内）").font(.headline)
                Spacer()
                if !settings.sharedDictionaryPath.isEmpty {
                    Button("読み直す") { store.reloadSharedIfNeeded(force: true) }
                    Button("外す") {
                        settings.sharedDictionaryPath = ""
                        store.reloadSharedIfNeeded()
                    }
                }
                Button("選択…", action: chooseShared)
            }
            Text("共有フォルダなどに置いた辞書（JSON）を、自分の辞書に加えて使います。撮影のたびに更新を確かめて読み直します。"
                 + "自分の辞書で「隠さない」にしたものは、共有の「常に隠す」より優先します。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if settings.sharedDictionaryPath.isEmpty {
                Text("未設定").font(.callout).foregroundStyle(.secondary)
            } else {
                Text((settings.sharedDictionaryPath as NSString).abbreviatingWithTildeInPath)
                    .font(.callout).lineLimit(1).truncationMode(.middle)
                if let shared = store.shared {
                    Text("常に隠す \(shared.alwaysMask.count) 件・隠さない \(shared.neverMask.count) 件")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let error = store.sharedError {
                    Text("⚠️ " + error + (store.shared != nil ? "（前に読めた内容を使っています）" : ""))
                        .font(.caption).foregroundStyle(.red)
                }
            }
            Text("作り方：自分の辞書に登録して「書き出し…」で JSON にし、共有フォルダに置いて各自が「選択…」で指定します。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { store.reloadSharedIfNeeded() }
    }

    private func chooseShared() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "社内で共有する辞書（JSON）を選んでください。このアプリからは書き換えません。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            _ = try MaskDictionary.load(from: url)
        } catch {
            alert("辞書のファイルとして読み込めませんでした。")
            return
        }
        settings.sharedDictionaryPath = url.path
        store.reloadSharedIfNeeded(force: true)
    }

    private func section(_ title: String, note: String, list: WritableKeyPath<MaskDictionary, [MaskDictionary.Entry]>,
                         showsDetail: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("追加") { store.dictionary[keyPath: list].append(.init(text: "")) }
            }
            Text(note).font(.caption).foregroundStyle(.secondary)
            List {
                ForEach(store.dictionary[keyPath: list]) { entry in
                    row(entry.id, list: list, showsDetail: showsDetail)
                }
            }
            .listStyle(.bordered)
        }
    }

    private func row(_ id: UUID, list: WritableKeyPath<MaskDictionary, [MaskDictionary.Entry]>, showsDetail: Bool) -> some View {
        let entry = binding(id, list: list)
        return HStack(spacing: 8) {
            TextField("文字列", text: entry.text)
                .textFieldStyle(.roundedBorder)
                .foregroundStyle(entry.wrappedValue.isValid ? Color.primary : Color.red)
                .help(entry.wrappedValue.isValid ? "" : "正規表現が正しくないため、使われません")
            if !entry.wrappedValue.isRegex {
                TextField("別の表記（カンマ区切り。例：Yamada, 山田さん）", text: Binding(
                    get: { entry.wrappedValue.aliases.joined(separator: ",") },
                    set: { entry.wrappedValue.aliases = $0.isEmpty ? [] : $0
                        .replacingOccurrences(of: "、", with: ",").components(separatedBy: ",") }))
                    .textFieldStyle(.roundedBorder)
            }
            if showsDetail {
                Picker("", selection: entry.category) {
                    ForEach([CandidateCategory.custom, .person, .organization, .address], id: \.self) {
                        Text($0.displayName).tag($0)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
            }
            Toggle("正規表現", isOn: entry.isRegex)
            Button { store.dictionary[keyPath: list].removeAll { $0.id == id } } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("削除")
        }
    }

    /// 行が消えた直後に参照されても落ちないよう、ID で引く
    private func binding(_ id: UUID, list: WritableKeyPath<MaskDictionary, [MaskDictionary.Entry]>) -> Binding<MaskDictionary.Entry> {
        Binding(
            get: { store.dictionary[keyPath: list].first { $0.id == id } ?? .init(id: id, text: "") },
            set: { value in
                if let i = store.dictionary[keyPath: list].firstIndex(where: { $0.id == id }) {
                    store.dictionary[keyPath: list][i] = value
                }
            })
    }

    private func importJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "読み込んだ登録を、今の辞書に追加します。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            store.dictionary.merge(try MaskDictionary.load(from: url))
        } catch {
            alert("辞書のファイルとして読み込めませんでした。")
        }
    }

    private func exportJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "maskshot-dictionary.json"
        panel.message = "登録した名前や社名がそのまま書き出されます。保存先に注意してください。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try store.dictionary.save(to: url) } catch { alert("書き出せませんでした。") }
    }

    private func alert(_ message: String) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = message
        a.runModal()
    }
}

final class DictionaryWindowController: NSWindowController {
    static let shared = DictionaryWindowController()

    private convenience init() {
        let window = NSWindow(contentViewController: NSHostingController(rootView: DictionaryView(store: .shared)))
        window.title = "MaskShot 辞書"
        window.styleMask = [.titled, .closable, .resizable]
        window.setContentSize(CGSize(width: 780, height: 700))
        window.isReleasedWhenClosed = false
        self.init(window: window)
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        if window?.isVisible != true { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }
}
