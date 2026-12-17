import Foundation

/// 撮影直後の原本（マスク前の画像）を置く一時フォルダを管理する。
///
/// - 置き場所は `NSTemporaryDirectory()` 配下のみ。iCloud で同期される場所には置かない。
/// - 確定・破棄の時点で `remove(_:)` し、起動時には `sweep()` で残りを掃除する。
public final class TempCaptureStore {
    public let directory: URL
    private let fileManager: FileManager

    public init(
        baseDirectory: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
        folderName: String = "MaskShotCaptures",
        fileManager: FileManager = .default
    ) {
        self.directory = baseDirectory.appendingPathComponent(folderName, isDirectory: true)
        self.fileManager = fileManager
    }

    /// 新しい撮影用のファイル URL を作る（ファイル自体は screencapture が作る）。
    public func makeCaptureURL() throws -> URL {
        try ensureDirectory()
        return directory.appendingPathComponent("\(UUID().uuidString).png")
    }

    /// 一時ファイルを削除する。この管理フォルダの外のファイルは消さない。
    @discardableResult
    public func remove(_ url: URL) -> Bool {
        guard contains(url) else { return false }
        do {
            try fileManager.removeItem(at: url)
            return true
        } catch {
            return !fileManager.fileExists(atPath: url.path)
        }
    }

    /// 残っている一時ファイルをすべて削除し、削除した件数を返す。
    @discardableResult
    public func sweep() -> Int {
        guard let items = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: []
        ) else { return 0 }
        var removed = 0
        for item in items where (try? fileManager.removeItem(at: item)) != nil {
            removed += 1
        }
        return removed
    }

    /// 管理フォルダに残っているファイル（テスト・確認用）。
    public func remainingFiles() -> [URL] {
        (try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: []
        )) ?? []
    }

    func contains(_ url: URL) -> Bool {
        let dir = directory.standardizedFileURL.resolvingSymlinksInPath().path
        let target = url.standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent().path
        return dir == target
    }

    private func ensureDirectory() throws {
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
    }
}
