import AppKit
import ImageIO
import MaskShotCore
import ScreenCaptureKit

/// スクロール撮影：範囲を選び、スクロールしながら撮って 1 枚につなぐ。
///
/// フレームはメモリにだけ置き、つないだ 1 枚だけを一時フォルダに書く。
@MainActor
final class ScrollCaptureService {
    enum Outcome {
        case cancelled
        /// note：つなぎ目について、編集画面で伝えること
        case captured(note: String?)
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private enum Method { case automatic, manual }
    private enum Stop { case finish, cancel }

    private static let escapeHotKeyID: UInt32 = 900
    private var stop: Stop?
    /// 自動のとき、空白が続いたので止めた
    private var endedBlank = false
    private var isShooting = false
    private var selection: RegionSelection?
    private(set) var isCapturing = false

    /// 撮影中にもう一度ショートカットを押したとき：ここまでで終える
    func finishEarly() {
        if isShooting { stop = stop ?? .finish }
    }

    func capture(to url: URL) async throws -> Outcome {
        guard !isCapturing else { return .cancelled }
        isCapturing = true
        stop = nil
        // 撮影する相手のアプリが前面のままでも Esc が効くように、撮影のあいだだけ登録する
        HotKeyCenter.shared.register(id: Self.escapeHotKeyID, shortcut: Shortcut(keyCode: 53, modifiers: [])) { [weak self] in
            MainActor.assumeIsolated { self?.escapePressed() }
        }
        defer {
            HotKeyCenter.shared.unregister(id: Self.escapeHotKeyID)
            isCapturing = false
            isShooting = false
        }

        let selection = RegionSelection()
        self.selection = selection
        let choice = await selection.run()
        self.selection = nil
        guard let choice else { return .cancelled }

        var method: Method = choice.automatic ? .automatic : .manual
        if method == .automatic, !PermissionGuide.canPostEvents {
            switch PermissionGuide.askForPostEvents() {
            case .manual: method = .manual
            case .cancel: return .cancelled
            }
        }
        return try await shoot(choice.region, method: method, to: url)
    }

    /// 選んでいるあいだは取り消し、撮っているあいだは「ここまでで終える」
    private func escapePressed() {
        if isShooting { stop = stop ?? .finish } else { selection?.cancel() }
    }

    // MARK: - 撮影

    private func shoot(_ region: ScreenRegion, method: Method, to url: URL) async throws -> Outcome {
        isShooting = true
        let frame = RegionFrame(region)
        // 自動のときはカーソルを範囲の中へ戻し続けるので、ボタンは出さず Esc だけで止める
        let hud = ScrollHUD(region: region, showsButtons: method == .manual)
        hud.onFinish = { [weak self] in self?.stop = .finish }
        hud.onCancel = { [weak self] in self?.stop = .cancel }
        defer { frame.close(); hud.close() }

        let camera = try await RegionCamera(region)
        let stitcher = ScrollStitcher()
        var endedLost = false, reachedLimit = false
        endedBlank = false

        switch method {
        case .automatic:
            hud.show("自動でスクロールしています…", detail: Self.automaticHint)
            reachedLimit = try await scrollAutomatically(region, camera: camera, stitcher: stitcher, hud: hud)
        case .manual:
            hud.show("ゆっくり下へスクロールしてください", detail: "Esc：ここまでで終える")
            while stop == nil {
                let image = try await camera.shoot()
                let outcome = await Self.add(image, to: stitcher)
                switch outcome {
                case .lost:
                    endedLost = true
                    hud.show("速すぎてつながりません。少し上へ戻してください", detail: "Esc：ここまでで終える", isWarning: true)
                case .started, .unchanged, .moved:
                    endedLost = false
                    hud.show("ゆっくり下へスクロールしてください", detail: progress(stitcher, region))
                case .full:
                    reachedLimit = true
                    stop = stop ?? .finish
                }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
        if stop == .cancel { return .cancelled }

        hud.show("1 枚につないでいます…", detail: "")
        let scale = region.scale
        let trims = endedBlank
        let written = await Task.detached(priority: .userInitiated) { () -> Bool in
            guard let image = stitcher.compose(trimsBlankTail: trims) else { return false }
            return Self.write(image, scale: scale, to: url)
        }.value
        guard written else { throw Failure(errorDescription: "撮影した画像をつなげませんでした。") }

        var notes: [String] = []
        if stitcher.height <= region.pixelHeight {
            notes.append("スクロールを検出できませんでした。写っているのは 1 画面分だけです。")
        }
        if stitcher.uncertainJoins > 0 {
            notes.append("つなぎ目 \(stitcher.uncertainJoins) か所は、位置を確かめられず推定でつないでいます。行の欠けや重なりがないか確認してください。")
        }
        if endedLost { notes.append("最後のほうは、つながりが見つからず入っていません。") }
        if reachedLimit { notes.append("高さの上限に達したため、途中で止めました。") }
        if endedBlank { notes.append("中身のない部分が続いたため、そこで止めて末尾の空白を切り落としました。続きが必要なら「自分でスクロール」で撮り直してください。") }
        return .captured(note: notes.isEmpty ? nil : notes.joined(separator: "\n"))
    }

    private static let automaticHint = "Esc で止める（撮影中はマウスを使えません）"

    private func progress(_ stitcher: ScrollStitcher, _ region: ScreenRegion, automatic: Bool = false) -> String {
        let screens = Double(stitcher.height) / Double(max(1, region.pixelHeight))
        return String(format: "%.1f 画面分　", screens) + (automatic ? Self.automaticHint : "Esc：ここまでで終える")
    }

    /// 最後まで（または上限まで）スクロールしながら撮る。上限で止まったら true
    private func scrollAutomatically(_ region: ScreenRegion, camera: RegionCamera, stitcher: ScrollStitcher,
                                     hud: ScrollHUD) async throws -> Bool {
        let wheel = ScrollWheel(region)
        defer { wheel.restoreCursor() }
        _ = await Self.add(try await camera.shoot(), to: stitcher)

        let step = max(40, Int(region.rect.height * 0.55))
        var direction = 1, flipped = false, still = 0
        var lastMove: Int?
        while stop == nil {
            await wheel.scroll(by: step * direction)
            let image = try await settled(camera)
            if stop != nil { break }
            let expected = lastMove ?? Int(CGFloat(step) * region.scale)
            switch await Self.add(image, to: stitcher, expected: expected, usesEstimate: true) {
            case .moved(let n) where n > 0:
                still = 0
                lastMove = n
                // 表計算の空白行などで、いつまでも終わらないのを防ぐ
                if stitcher.blankTail >= region.pixelHeight * 3 / 2 {
                    endedBlank = true
                    return false
                }
            case .moved:
                // 逆へ動いた（スクロールの向きの設定やアプリによる）
                if !flipped { direction = -direction; flipped = true } else { return false }
            case .unchanged:
                still += 1
                if still >= 2 {
                    // 一度も動いていなければ、逆向きも試す
                    guard lastMove == nil, !flipped else { return false }
                    direction = -direction
                    flipped = true
                    still = 0
                } else {
                    try? await Task.sleep(for: .milliseconds(500)) // 続きの読み込みを待つ
                }
            case .full: return true
            case .started, .lost: break
            }
            hud.show("自動でスクロールしています…", detail: progress(stitcher, region, automatic: true))
        }
        return false
    }

    /// 画面が止まるまで待って撮る。動画などで止まらないときは、しばらくして諦める
    private func settled(_ camera: RegionCamera) async throws -> CGImage {
        try? await Task.sleep(for: .milliseconds(150))
        var last = try await camera.shoot()
        for _ in 0..<15 where stop == nil {
            try? await Task.sleep(for: .milliseconds(70))
            let next = try await camera.shoot()
            let previous = last
            last = next
            if await Task.detached(operation: { ScrollStitcher.isSame(previous, next) }).value { break }
        }
        return last
    }

    private nonisolated static func add(_ image: CGImage, to stitcher: ScrollStitcher, expected: Int? = nil,
                                        usesEstimate: Bool = false) async -> ScrollStitcher.Outcome {
        await Task.detached(priority: .userInitiated) {
            stitcher.add(image, expected: expected, usesEstimate: usesEstimate)
        }.value
    }

    private nonisolated static func write(_ image: CGImage, scale: CGFloat, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return false }
        let dpi = 72 * scale
        CGImageDestinationAddImage(destination, image, [
            kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi,
        ] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }
}

/// 画面上の撮影範囲
struct ScreenRegion {
    let screen: NSScreen
    /// AppKit の座標（左下原点・全画面共通）
    let rect: CGRect

    var scale: CGFloat { screen.backingScaleFactor }
    var pixelHeight: Int { Int(rect.height * scale) }

    /// そのディスプレイの左上を原点とした範囲
    var displayRect: CGRect {
        CGRect(x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// 中心。CGEvent の座標（メインディスプレイの左上が原点）
    var eventCenter: CGPoint {
        CGPoint(x: rect.midX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - rect.midY)
    }
}

/// 決まった範囲を繰り返し撮る。このアプリ自身のウィンドウとマウスカーソルは写さない
private struct RegionCamera {
    private let filter: SCContentFilter
    private let configuration: SCStreamConfiguration

    @MainActor
    init(_ region: ScreenRegion) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let number = region.screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        guard let display = content.displays.first(where: { $0.displayID == number }) else {
            throw ScrollCaptureService.Failure(errorDescription: "撮影するディスプレイが見つかりませんでした。")
        }
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        configuration = SCStreamConfiguration()
        configuration.sourceRect = region.displayRect
        configuration.width = Int(region.rect.width * region.scale)
        configuration.height = region.pixelHeight
        configuration.showsCursor = false
        configuration.captureResolution = .best
    }

    func shoot() async throws -> CGImage {
        try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}

/// 撮影範囲の上で、スクロールの操作を送る
@MainActor
private final class ScrollWheel {
    private let center: CGPoint
    private let original: CGPoint?

    init(_ region: ScreenRegion) {
        center = region.eventCenter
        original = CGEvent(source: nil)?.location
        CGWarpMouseCursorPosition(center) // スクロールはカーソルの下のウィンドウに届く
    }

    func restoreCursor() {
        if let original { CGWarpMouseCursorPosition(original) }
    }

    /// 正の値で下へ（ポイント）。一度に大きく送ると無視するアプリがあるので、細かく分ける
    func scroll(by amount: Int) async {
        var rest = amount
        while rest != 0 {
            let part = max(-100, min(100, rest))
            rest -= part
            if let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                   wheel1: Int32(-part), wheel2: 0, wheel3: 0) {
                event.location = center
                event.flags = [] // 押されている修飾キーで拡大などにならないように
                event.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }
}
