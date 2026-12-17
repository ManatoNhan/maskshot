import AppKit
import MaskShotCore
import UniformTypeIdentifiers

/// 焼き込み済みの画像をクリップボードへコピー・保存する。
final class OutputService {
    enum OutputError: LocalizedError {
        case folderUnavailable(String)
        case writeFailed(Error)

        var errorDescription: String? {
            switch self {
            case .folderUnavailable(let name): return "既定フォルダ「\(name)」に保存できません。保存ダイアログで保存先を選んでください。"
            case .writeFailed(let error): return "保存に失敗しました: \(error.localizedDescription)"
            }
        }
    }

    private let settings: AppSettings

    init(settings: AppSettings = .shared) {
        self.settings = settings
    }

    /// クリップボードには焼き込み済みの画像だけを置く。
    func copyToPasteboard(pngData: Data) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(pngData, forType: .png)
        // TIFF しか読まないアプリ向け（同じ焼き込み済みの画像から作る）
        if let tiff = NSBitmapImageRep(data: pngData)?.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        pasteboard.writeObjects([item])
    }

    /// 保存する。保存できたら保存先 URL、ユーザーが取り消したら nil。
    /// - Parameters:
    ///   - fileName: 決まった名前で保存するとき（開いたファイルなど）。nil ならテンプレートから作る
    ///   - contentType: 画像以外（PDF）を保存するとき
    func save(
        data: Data,
        format: OutputFormat,
        date: Date,
        fileName: String? = nil,
        contentType: UTType? = nil,
        presentingWindow: NSWindow?,
        completion: @escaping (Result<URL?, Error>) -> Void
    ) {
        let template = FileNameTemplate(settings.fileNameTemplate)
        let fileName = fileName ?? template.fileName(for: date, format: format)

        if settings.saveMode == .defaultFolder, let folder = settings.saveFolderURL {
            guard isWritableDirectory(folder) else {
                completion(.failure(OutputError.folderUnavailable(folder.lastPathComponent)))
                return
            }
            let url = FileNameTemplate.uniqueURL(in: folder, fileName: fileName)
            completion(Result { try write(data, to: url); return url })
            return
        }

        presentSavePanel(data: data, contentType: contentType ?? format.contentType, fileName: fileName,
                         presentingWindow: presentingWindow, completion: completion)
    }

    func presentSavePanel(
        data: Data,
        contentType: UTType,
        fileName: String,
        presentingWindow: NSWindow?,
        completion: @escaping (Result<URL?, Error>) -> Void
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [contentType]
        panel.nameFieldStringValue = fileName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if let last = settings.lastSaveDirectory, isWritableDirectory(last) {
            panel.directoryURL = last
        }

        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            guard response == .OK, let url = panel.url else {
                completion(.success(nil))
                return
            }
            self.settings.lastSaveDirectory = url.deletingLastPathComponent()
            completion(Result { try self.write(data, to: url); return url })
        }

        if let window = presentingWindow {
            panel.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(panel.runModal())
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw OutputError.writeFailed(error)
        }
    }

    private func isWritableDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            && isDir.boolValue
            && FileManager.default.isWritableFile(atPath: url.path)
    }
}
