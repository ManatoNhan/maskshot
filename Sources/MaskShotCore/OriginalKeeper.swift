import Foundation

/// 設定で ON にしたときだけ、マスク前の原本を指定フォルダに残す。
public enum OriginalKeeper {
    /// 確定した画像の原本をコピーする。名前で原本とわかるようにし、本人だけが読める権限にする
    @discardableResult
    public static func keep(_ source: URL, in folder: URL, date: Date, template: FileNameTemplate) throws -> URL {
        let url = FileNameTemplate.uniqueURL(in: folder, fileName: template.baseName(for: date) + "-原本.png")
        let data = try Data(contentsOf: source)
        guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }

    /// iCloud で同期されうる場所か（iCloud Drive、デスクトップ、書類）
    public static func mayBeSynced(_ folder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let path = folder.standardizedFileURL.path + "/"
        return ["Desktop", "Documents", "Library/Mobile Documents", "Library/CloudStorage"].contains {
            path.hasPrefix(home.appendingPathComponent($0).path + "/")
        }
    }
}
