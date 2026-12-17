import Foundation
import MaskShotCore

/// `/usr/sbin/screencapture` を呼んで撮影する。範囲選択の UI は自作しない。
final class CaptureService {
    enum CaptureError: LocalizedError {
        case failedToLaunch(Error)

        var errorDescription: String? {
            switch self {
            case .failedToLaunch(let error): return "screencapture を起動できませんでした: \(error.localizedDescription)"
            }
        }
    }

    private static let executable = URL(fileURLWithPath: "/usr/sbin/screencapture")
    private var running: Process?

    var isCapturing: Bool { running != nil }

    /// 撮影して画像ファイルができたら true。ユーザーが Esc で取り消したら false。
    func capture(_ mode: CaptureMode, to url: URL, completion: @escaping (Result<Bool, Error>) -> Void) {
        guard running == nil else {
            completion(.success(false))
            return
        }
        guard let arguments = mode.screencaptureArguments else {
            completion(.success(false))
            return
        }
        run(arguments, to: url, completion: completion)
    }

    /// 決まった範囲を、選ばせずに撮る。rect はメインディスプレイの左上が原点のポイント座標
    func capture(rect: CGRect, to url: URL, completion: @escaping (Result<Bool, Error>) -> Void) {
        guard running == nil else {
            completion(.success(false))
            return
        }
        let r = rect.integral
        run(["-x", "-R", "\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))"], to: url, completion: completion)
    }

    private func run(_ arguments: [String], to url: URL, completion: @escaping (Result<Bool, Error>) -> Void) {
        let process = Process()
        process.executableURL = Self.executable
        process.arguments = arguments + [url.path]
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.running = nil
                let exists = FileManager.default.fileExists(atPath: url.path)
                completion(.success(exists))
            }
        }
        do {
            try process.run()
            running = process
        } catch {
            completion(.failure(CaptureError.failedToLaunch(error)))
        }
    }
}
