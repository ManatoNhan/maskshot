import Combine
import Foundation
import MaskShotCore

/// 辞書の読み書き。Application Support の JSON に保存する。
final class DictionaryStore: ObservableObject {
    static let shared = DictionaryStore()

    @Published var dictionary: MaskDictionary {
        didSet { if dictionary != oldValue { save() } }
    }
    @Published private(set) var errorMessage: String?

    private let url: URL

    init(url: URL = URL.applicationSupportDirectory.appendingPathComponent("MaskShot/dictionary.json")) {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else {
            dictionary = MaskDictionary()
            return
        }
        do {
            dictionary = try MaskDictionary.load(from: url)
        } catch {
            // 読めないファイルを空の辞書で上書きしないよう、名前を変えて残す
            dictionary = MaskDictionary()
            let backup = url.deletingPathExtension().appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: backup)
            errorMessage = "辞書を読み込めませんでした。元のファイルは \(backup.lastPathComponent) として残しています。"
            Log.app.error("辞書の読み込みに失敗しました")
        }
    }

    // MARK: - 共有の辞書（社内で配る。このアプリからは書き換えない）

    @Published private(set) var shared: MaskDictionary?
    @Published private(set) var sharedError: String?
    @Published private(set) var sharedLoadedAt: Date?
    private var sharedStamp: (path: String, modified: Date?)?

    /// 検出に使う辞書：自分の辞書＋共有の辞書。共有のファイルが更新されていたら読み直す
    var effective: MaskDictionary {
        reloadSharedIfNeeded()
        return MaskDictionary.combined(personal: dictionary, shared: shared)
    }

    /// 共有の辞書を読む。ファイルの更新日時が変わっていなければ読み直さない（force で必ず読む）
    func reloadSharedIfNeeded(force: Bool = false) {
        guard let url = AppSettings.shared.sharedDictionaryURL else {
            if shared != nil || sharedError != nil { shared = nil; sharedError = nil; sharedStamp = nil; sharedLoadedAt = nil }
            return
        }
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if !force, let stamp = sharedStamp, stamp.path == url.path, stamp.modified == modified { return }
        sharedStamp = (url.path, modified)
        do {
            shared = try MaskDictionary.load(from: url)
            sharedError = nil
            sharedLoadedAt = Date()
        } catch {
            // 読めなくても、前に読めた内容があればそのまま使う（共有フォルダに一時的につながらないとき）
            sharedError = FileManager.default.fileExists(atPath: url.path)
                ? "共有の辞書を読み込めませんでした。ファイルの形式を確認してください。"
                : "共有の辞書が見つかりません。共有フォルダにつながっているか確認してください。"
            Log.app.error("共有の辞書の読み込みに失敗しました")
        }
    }

    private func save() {
        do {
            try dictionary.save(to: url)
            errorMessage = nil
        } catch {
            errorMessage = "辞書を保存できませんでした。"
            Log.app.error("辞書の保存に失敗しました")
        }
    }
}
