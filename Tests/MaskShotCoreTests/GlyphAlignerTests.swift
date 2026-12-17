import AppKit
import CoreText
import Testing
@testable import MaskShotCore

@Suite struct GlyphAlignerTests {
    /// 文字を描いた画像と、文字ごとの本当の左右の位置
    func render(_ text: String, size: CGFloat, dark: Bool = false) -> (CGImage, [(CGFloat, CGFloat)], CGRect) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size), .foregroundColor: dark ? NSColor.white : NSColor.black]))
        let w = Int(CTLineGetTypographicBounds(line, nil, nil, nil)) + 80, h = Int(size * 3)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: dark ? 0.1 : 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.textPosition = CGPoint(x: 40, y: size)
        CTLineDraw(line, ctx)
        let cells = text.indices.map { i -> (CGFloat, CGFloat) in
            let a = text.utf16.distance(from: text.startIndex, to: i)
            return (40 + CTLineGetOffsetForStringIndex(line, a, nil),
                    40 + CTLineGetOffsetForStringIndex(line, a + text[i].utf16.count, nil))
        }
        let box = CGRect(x: 38, y: CGFloat(h) - size * 2.1, width: cells.last!.1 - 36, height: size * 1.4)
        return (ctx.makeImage()!, cells, box)
    }

    @Test(arguments: [0, 6, 12] as [CGFloat], [false, true])
    func recoversShiftedPositions(shift: CGFloat, dark: Bool) throws {
        let text = "【JABC再構築】ポータル棚卸し"
        let (image, cells, box) = render(text, size: 14, dark: dark)
        let shifted: [CGRect?] = cells.enumerated().map { i, c in
            let d = i == 0 ? 0 : shift // 先頭以外がまとめてずれる
            return CGRect(x: c.0 + d, y: box.minY, width: c.1 - c.0, height: box.height)
        }
        let aligned = try #require(GlyphAligner(image: image)?.align(text: text, box: box, charBoxes: shifted))
        for (i, ch) in text.enumerated() where !"【】".contains(ch) {
            let r = try #require(aligned[i])
            #expect(r.minX >= cells[i].0 - 2 && r.maxX <= cells[i].1 + 2, "\(ch) \(r) \(cells[i])")
            #expect(r.width > (cells[i].1 - cells[i].0) * 0.5, "\(ch)")
        }
    }

    @Test func missedCharacterIsCoveredByNeighbors() throws {
        let (image, cells, box) = render("担当 高橋美咲です", size: 20)
        // OCR が「橋」を読み落とした
        let read = "担当 高美咲です"
        let kept = [0, 1, 2, 3, 5, 6, 7, 8]
        let boxes: [CGRect?] = zip(read, kept).map { ch, i in
            ch.isWhitespace ? nil : CGRect(x: cells[i].0, y: box.minY, width: cells[i].1 - cells[i].0, height: box.height)
        }
        let aligned = try #require(GlyphAligner(image: image)?.align(text: read, box: box, charBoxes: boxes))
        let taka = try #require(aligned[3]), mi = try #require(aligned[4])
        #expect(taka.union(mi).minX <= cells[3].0 + 2)
        #expect(taka.maxX >= cells[4].1 - 3 || mi.minX <= cells[4].0 + 3, "\(taka) \(mi)")
    }

    @Test func blankImageFallsBack() {
        let (image, _, box) = render("  ", size: 14)
        let boxes: [CGRect?] = [CGRect(x: 40, y: 10, width: 14, height: 14), CGRect(x: 54, y: 10, width: 14, height: 14)]
        #expect(GlyphAligner(image: image)?.align(text: "山田", box: box, charBoxes: boxes) == nil)
    }

    @Test func ellipsisIsIncluded() {
        #expect(CandidateBuilder.includingEllipsis(0..<3, in: "山田太…") == 0..<4)
        #expect(CandidateBuilder.includingEllipsis(0..<3, in: "山田太..の件") == 0..<3)
    }
}

@Suite struct DroppedCharacterTests {
    /// OCR が「青柳」を「青」と読み落としても、どちらの字も「青」の範囲に入る
    @Test func droppedCharacterStaysWithItsNeighbor() throws {
        let t = GlyphAlignerTests()
        let full = "いつもお世話になっております。カガミ商事の青柳です。"
        let (image, cells, box) = t.render(full, size: 13)
        let read = "いつもお世話になっております。カガミ商事の青です。"
        // Vision と同じく、読み落とした後ろが少しずつずれて詰まった位置を渡す
        let n = read.count
        let step = (cells.last!.1 - cells[0].0) / CGFloat(n)
        let boxes: [CGRect?] = (0..<n).map { CGRect(x: cells[0].0 + step * CGFloat($0), y: box.minY, width: step, height: box.height) }
        let aligned = try #require(GlyphAligner(image: image)?.align(text: read, box: box, charBoxes: boxes))
        let i = Array(read).firstIndex(of: "青")!
        let r = try #require(aligned[i])
        #expect(r.minX <= cells[i].0 + 2 && r.maxX >= cells[i + 1].1 - 2, "\(r) \(cells[i]) \(cells[i + 1])")
    }
}
