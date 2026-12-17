import Foundation

/// ファイル名テンプレート。`DateFormatter` の書式（例: `yyyyMMdd-HHmmss`）で日時を埋め込む。
/// 固定の文字列を入れたいときは `'shot'-yyyyMMdd` のように単引用符で囲む。
public struct FileNameTemplate: Equatable, Sendable {
    public static let defaultPattern = "yyyyMMdd-HHmmss"

    public var pattern: String

    public init(_ pattern: String) {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        self.pattern = trimmed.isEmpty ? Self.defaultPattern : trimmed
    }

    /// 拡張子を含まないファイル名を返す。
    public func baseName(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        let raw = formatter.string(from: date)
        let sanitized = Self.sanitize(raw)
        return sanitized.isEmpty ? "screenshot" : sanitized
    }

    public func fileName(for date: Date, format: OutputFormat, timeZone: TimeZone = .current) -> String {
        "\(baseName(for: date, timeZone: timeZone)).\(format.fileExtension)"
    }

    /// ファイル名に使えない文字を置き換える。
    static func sanitize(_ name: String) -> String {
        var result = name.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasPrefix(".") { result.removeFirst() }
        return result
    }

    /// `directory` 内で既存ファイルとぶつからない URL を返す（`name.png` → `name-2.png` …）。
    public static func uniqueURL(
        in directory: URL,
        fileName: String,
        fileManager: FileManager = .default
    ) -> URL {
        let first = directory.appendingPathComponent(fileName)
        guard fileManager.fileExists(atPath: first.path) else { return first }
        let ext = (fileName as NSString).pathExtension
        let base = (fileName as NSString).deletingPathExtension
        var index = 2
        while true {
            let candidateName = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName)
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
            index += 1
        }
    }
}
