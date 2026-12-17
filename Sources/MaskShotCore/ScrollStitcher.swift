import CoreGraphics
import Foundation

/// スクロールしながら撮ったフレームを、縦に 1 枚へつなぐ。
///
/// 新しく見えた部分は各フレームの下側から取る。そのため固定ヘッダーは最初の 1 回だけ、
/// 固定フッターは最後の 1 回だけ写る。
public final class ScrollStitcher: @unchecked Sendable {
    public enum Outcome: Equatable, Sendable {
        case started
        case unchanged
        /// 下へ動いた量（上へ戻ったときは負）
        case moved(Int)
        /// 重なりが見つからない。前のフレームを基準のまま残すので、戻れば続けられる
        case lost
        /// 高さの上限に達した。このフレームは加えていない
        case full
    }

    private struct Frame {
        var image: CGImage
        /// 最初のフレームの上端を 0 とした位置
        var position: Int
    }

    public let maxHeight: Int
    private var kept: [Frame] = []
    /// 一番下まで進んだフレーム（まだ kept に入れていないもの）
    private var deepest: Frame?
    private var reference: (signature: FrameSignature, position: Int)?
    private var footer: Int?
    private var lastShift: Int?

    /// ずれ幅を決めきれず、推定でつないだ箇所の数
    public private(set) var uncertainJoins = 0

    /// 中身のある最後の行（つないだ画像の y）。固定フッターより上だけを見る
    private var lastContent = 0
    /// 中身を調べ終えた所（つないだ画像の y、ここより上は調べた）
    private var scanned = 0

    /// 末尾で、中身のない行が続いている高さ（表計算の空白行など）
    public var blankTail: Int {
        guard let first = kept.first else { return 0 }
        return first.image.height > 0 ? max(0, scanned - lastContent - 1) : 0
    }

    /// 新しく見えた行の中身を調べる。position：フレームの上端の位置
    private func scan(_ signature: FrameSignature, at position: Int) {
        let end = position + signature.height - (footer ?? 0)
        var y = max(scanned, position + 1)
        while y < end {
            if signature.hasContent(row: y - position) { lastContent = y }
            y += 1
        }
        scanned = max(scanned, end)
    }

    public init(maxHeight: Int = 40_000) { self.maxHeight = maxHeight }

    /// 画面が止まっているか（スクロールの途中でないか）
    public static func isSame(_ a: CGImage, _ b: CGImage) -> Bool {
        guard let x = FrameSignature(a), let y = FrameSignature(b) else { return false }
        return x.match(to: y, expected: nil) == .unchanged
    }

    /// つないだ画像の、いまの高さ
    public var height: Int {
        guard let first = kept.first else { return 0 }
        return first.image.height + (deepest ?? kept.last!).position
    }

    /// - Parameters:
    ///   - expected: 送ったスクロール量から見込まれるずれ（自動のとき）
    ///   - usesEstimate: 重なりが見つからないとき、expected の分だけ動いたとみなしてつなぐ
    public func add(_ image: CGImage, expected: Int? = nil, usesEstimate: Bool = false) -> Outcome {
        guard let signature = FrameSignature(image) else { return .lost }
        guard let reference else {
            kept = [Frame(image: image, position: 0)]
            self.reference = (signature, 0)
            scan(signature, at: 0)
            return .started
        }
        guard image.width == kept[0].image.width, image.height == kept[0].image.height else { return .lost }

        let shift: Int, uncertain: Bool
        switch reference.signature.match(to: signature, expected: expected ?? lastShift) {
        case .unchanged:
            return .unchanged
        case .moved(let s, let ambiguous, let staticBottom):
            shift = s
            uncertain = ambiguous
            footer = min(footer ?? staticBottom, staticBottom)
        case .lost:
            guard usesEstimate, let expected, expected > 0, expected < image.height else { return .lost }
            shift = expected
            uncertain = true
        }

        let position = reference.position + shift
        let bottom = (deepest ?? kept.last!).position
        if position > bottom {
            guard image.height + position <= maxHeight else { return .full }
            // 間が空きすぎる前に、ひとつ前のフレームを残す（すべては残さずメモリを節約する）
            if let deepest, position - kept.last!.position > image.height / 2 { kept.append(deepest) }
            deepest = Frame(image: image, position: position)
            if uncertain { uncertainJoins += 1 }
            scan(signature, at: position)
        }
        self.reference = (signature, position)
        lastShift = shift
        return .moved(shift)
    }

    /// ここまでのフレームを 1 枚にする。
    /// trimsBlankTail：末尾の中身のない行を、少しの余白を残して切り落とす（固定フッターは残す）
    public func compose(trimsBlankTail: Bool = false) -> CGImage? {
        guard let image = composeAll() else { return nil }
        guard trimsBlankTail, blankTail > Self.blankMargin else { return image }
        let foot = min(footer ?? 0, image.height)
        let keep = min(image.height - foot, lastContent + 1 + Self.blankMargin)
        guard keep < image.height - foot, let body = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: keep))
        else { return image }
        guard foot > 0, let tail = image.cropping(to: CGRect(x: 0, y: image.height - foot, width: image.width, height: foot)),
              let ctx = CGContext(data: nil, width: image.width, height: keep + foot, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return body }
        ctx.draw(body, in: CGRect(x: 0, y: foot, width: image.width, height: keep))
        ctx.draw(tail, in: CGRect(x: 0, y: 0, width: image.width, height: foot))
        return ctx.makeImage()
    }

    /// 切り落とすとき、最後の中身の下に残す余白
    static let blankMargin = 24

    private func composeAll() -> CGImage? {
        guard let first = kept.first else { return nil }
        let frames = kept + (deepest.map { [$0] } ?? [])
        guard frames.count > 1 else { return first.image }

        let width = first.image.width, frameHeight = first.image.height
        let total = frameHeight + frames.last!.position
        let largest = zip(frames, frames.dropFirst()).map { $1.position - $0.position }.max()!
        // 無地のために大きく見積もった帯で、切り出す範囲が画像の外に出ないようにする
        let foot = max(0, min(footer ?? 0, frameHeight - largest))

        guard let ctx = CGContext(data: nil, width: width, height: total, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: first.image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.interpolationQuality = .none

        /// image の rows を、出来上がりの y（上から）に置く
        func put(_ image: CGImage, rows: Range<Int>, at y: Int) {
            guard !rows.isEmpty, let part = image.cropping(to: CGRect(x: 0, y: rows.lowerBound, width: width, height: rows.count))
            else { return }
            ctx.draw(part, in: CGRect(x: 0, y: total - y - rows.count, width: width, height: rows.count))
        }

        put(first.image, rows: 0..<(frameHeight - foot), at: 0)
        for (previous, frame) in zip(frames, frames.dropFirst()) {
            let added = frame.position - previous.position
            let end = frameHeight - foot
            put(frame.image, rows: (end - added)..<end, at: previous.position + end)
        }
        put(frames.last!.image, rows: (frameHeight - foot)..<frameHeight, at: total - foot)
        return ctx.makeImage()
    }
}
