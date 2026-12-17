import CoreGraphics
import Foundation

/// PDF を 1 枚の縦長の画像にして編集し、確定後にページごとに切り分けて PDF に戻す。
///
/// 書き出す PDF は画像だけでできている（文字のデータ・注釈・しおり・メタデータは持ち越さない）。
/// 元の PDF の文字データを残すと、塗りつぶした下の文字を選択やコピーで読み出せてしまうため。
public enum PDFPages {
    public enum Failure: Error, Equatable {
        case unreadable
        case locked
        case empty
    }

    /// 縦長の画像の中での 1 ページの位置
    public struct Page: Equatable, Sendable {
        /// 画像のピクセル座標（左上原点）
        public var rect: CGRect
        /// 元の PDF でのページ番号（1 から）
        public var number: Int

        public init(rect: CGRect, number: Int) {
            self.rect = rect
            self.number = number
        }
    }

    public struct Rendered {
        public let image: CGImage
        public let pages: [Page]
        /// 1 ポイント（1/72 インチ）あたりのピクセル数
        public let pixelsPerPoint: CGFloat
    }

    /// 1 つの画面で開くページの上限（メモリと文字認識の時間のため）
    public static let pagesPerEditor = 20
    /// 縦長の画像の高さの上限（ピクセル）
    public static let maxHeight = 40_000
    /// ページのあいだのすき間（ピクセル）
    public static let gap = 24

    public static func open(_ url: URL) throws -> CGPDFDocument {
        guard let doc = CGPDFDocument(url as CFURL) else { throw Failure.unreadable }
        if doc.isEncrypted && !doc.isUnlocked && !doc.unlockWithPassword("") { throw Failure.locked }
        guard doc.numberOfPages > 0 else { throw Failure.empty }
        return doc
    }

    /// 1 つの画面に収める範囲に分ける（例：45 ページ → 1–20, 21–40, 41–45）
    public static func chunks(pageCount: Int, scale: CGFloat, sizes: (Int) -> CGSize,
                              perEditor: Int = pagesPerEditor, maxHeight: Int = maxHeight) -> [ClosedRange<Int>] {
        var result: [ClosedRange<Int>] = []
        var start = 1, height = 0
        for n in 1...max(pageCount, 1) where pageCount > 0 {
            let h = Int((sizes(n).height * scale).rounded()) + gap
            if n > start && (n - start >= perEditor || height + h > maxHeight) {
                result.append(start...(n - 1))
                start = n
                height = 0
            }
            height += h
        }
        if pageCount > 0 { result.append(start...pageCount) }
        return result
    }

    /// 回転を反映したページの大きさ（ポイント）
    public static func size(of page: CGPDFPage) -> CGSize {
        let box = page.getBoxRect(.cropBox)
        let rotated = abs(page.rotationAngle) % 180 == 90
        return rotated ? CGSize(width: box.height, height: box.width) : box.size
    }

    /// 文字認識に十分な倍率。大きなページは横幅が 2,600px を超えないように下げる
    public static func scale(for doc: CGPDFDocument, pages: ClosedRange<Int>) -> CGFloat {
        let widest = pages.compactMap { doc.page(at: $0).map(size(of:)).map(\.width) }.max() ?? 595
        return max(1, min(2, 2600 / max(widest, 1)))
    }

    /// ページを白地に描き、すき間をあけて縦に並べる
    public static func render(_ doc: CGPDFDocument, pages range: ClosedRange<Int>, scale: CGFloat) throws -> Rendered {
        let pages = range.compactMap { n in doc.page(at: n).map { (n, $0) } }
        guard !pages.isEmpty else { throw Failure.empty }
        let sizes = pages.map { (n, page) -> (Int, CGPDFPage, CGSize) in
            let s = size(of: page)
            return (n, page, CGSize(width: (s.width * scale).rounded(), height: (s.height * scale).rounded()))
        }
        let width = Int(sizes.map(\.2.width).max() ?? 1)
        let height = sizes.reduce(0) { $0 + Int($1.2.height) } + gap * (sizes.count - 1)
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure.unreadable }
        // すき間の色（ページの境目が分かるように）
        ctx.setFillColor(CGColor(gray: 0.82, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .high

        var placed: [Page] = []
        var top = 0
        for (n, page, size) in sizes {
            let x = ((CGFloat(width) - size.width) / 2).rounded()
            // CGContext は左下原点。上から順に並べる
            let target = CGRect(x: x, y: CGFloat(height - top) - size.height, width: size.width, height: size.height)
            ctx.saveGState()
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(target)
            ctx.clip(to: target)
            let box = page.getBoxRect(.cropBox)
            ctx.translateBy(x: target.minX, y: target.minY)
            ctx.scaleBy(x: scale, y: scale)
            // 回転と原点のずれは getDrawingTransform に任せる（大きさは倍率をかける前のポイントで渡す）
            let unscaled = CGRect(x: 0, y: 0, width: size.width / scale, height: size.height / scale)
            ctx.concatenate(page.getDrawingTransform(.cropBox, rect: unscaled, rotate: 0, preserveAspectRatio: true))
            ctx.clip(to: box)
            ctx.drawPDFPage(page)
            ctx.restoreGState()
            placed.append(Page(rect: CGRect(x: x, y: CGFloat(top), width: size.width, height: size.height), number: n))
            top += Int(size.height) + gap
        }
        guard let image = ctx.makeImage() else { throw Failure.unreadable }
        return Rendered(image: image, pages: placed, pixelsPerPoint: scale)
    }

    /// 焼き込み済みの縦長の画像を、ページごとに切り出して PDF にする。
    /// - Parameters:
    ///   - pages: いまの画像の座標でのページの位置（トリミングで切れたページは切れたまま、外れたページは入れない）
    public static func makePDF(from image: CGImage, pages: [Page], pixelsPerPoint: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var media = CGRect(x: 0, y: 0, width: 595, height: 842)
        // 作成アプリなどの情報を付けない
        guard let ctx = CGContext(consumer: consumer, mediaBox: &media, [kCGPDFContextCreator: "" ] as CFDictionary) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var count = 0
        for page in pages {
            let r = page.rect.integral.intersection(bounds)
            guard !r.isNull, r.width >= 1, r.height >= 1, let piece = image.cropping(to: r) else { continue }
            var box = CGRect(x: 0, y: 0, width: r.width / pixelsPerPoint, height: r.height / pixelsPerPoint)
            let info = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary
            ctx.beginPDFPage(info)
            ctx.interpolationQuality = .high
            ctx.draw(piece, in: box)
            ctx.endPDFPage()
            count += 1
        }
        ctx.closePDF()
        return count > 0 ? data as Data : nil
    }

    /// 画像の座標でのページの位置を、トリミング後の画像の座標に直す
    public static func pages(_ pages: [Page], croppedAt origin: CGPoint, imageSize: CGSize) -> [Page] {
        let bounds = CGRect(origin: .zero, size: imageSize)
        return pages.compactMap { page in
            let r = page.rect.offsetBy(dx: -origin.x, dy: -origin.y).intersection(bounds)
            guard !r.isNull, r.width >= 1, r.height >= 1 else { return nil }
            return Page(rect: r, number: page.number)
        }
    }
}
