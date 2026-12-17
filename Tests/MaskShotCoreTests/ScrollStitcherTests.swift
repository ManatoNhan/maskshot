import AppKit
import Testing
@testable import MaskShotCore

/// 縦長のページを描き、窓からのぞいたフレームを作る
private struct Page {
    static let width = 800
    let image: CGImage
    let viewHeight: Int
    var header = 0, footer = 0, sidebar = 0

    /// 上から順に (行の高さ, 文字, 背景) を並べる
    init(height: Int, viewHeight: Int, header: Int = 0, footer: Int = 0, sidebar: Int = 0, text: (Int) -> String?) {
        self.viewHeight = viewHeight
        self.header = header
        self.footer = footer
        self.sidebar = sidebar
        image = Self.draw(height: height) { _ in
            for (i, y) in stride(from: 10, to: height - 30, by: 37).enumerated() {
                guard let t = text(i) else { continue }
                (t as NSString).draw(at: CGPoint(x: sidebar + 20, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 20)])
                NSColor.lightGray.setFill()
                CGRect(x: sidebar, y: y + 30, width: Self.width - sidebar, height: 1).fill()
            }
        }
    }

    static func draw(height: Int, _ body: (CGContext) -> Void) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        body(ctx)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    var maxScroll: Int { image.height - (viewHeight - header - footer) }

    func frame(_ scroll: Int, caret: Bool = false) -> CGImage {
        let part = image.cropping(to: CGRect(x: 0, y: scroll, width: Self.width, height: viewHeight - header - footer))!
        return Self.draw(height: viewHeight) { ctx in
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(viewHeight - footer))
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .none
            ctx.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
            ctx.restoreGState()
            let font: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 18)]
            if header > 0 {
                NSColor.systemTeal.setFill()
                CGRect(x: 0, y: 0, width: Self.width, height: header).fill()
                ("固定ヘッダー" as NSString).draw(at: CGPoint(x: 10, y: 10), withAttributes: font)
            }
            if footer > 0 {
                NSColor.systemYellow.setFill()
                CGRect(x: 0, y: viewHeight - footer, width: Self.width, height: footer).fill()
                ("固定フッター" as NSString).draw(at: CGPoint(x: 10, y: viewHeight - footer + 5), withAttributes: font)
            }
            if sidebar > 0 {
                for i in 0..<12 { ("メニュー\(i)" as NSString).draw(at: CGPoint(x: 10, y: header + 20 + i * 40), withAttributes: font) }
            }
            if caret { NSColor.black.setFill(); CGRect(x: 500, y: 200, width: 2, height: 20).fill() }
        }
    }
}

private extension Page {
    init(image: CGImage, viewHeight: Int) {
        self.image = image
        self.viewHeight = viewHeight
    }

    /// 表計算のような画面：行番号の列、罫線、1 行おきの色帯。文字は先頭の filled 行だけ
    static func sheet(rows: Int, filled: Int, viewHeight: Int) -> Page {
        let rowHeight = 24
        let image = draw(height: rows * rowHeight) { _ in
            let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12)]
            for r in 0..<rows {
                let y = r * rowHeight
                if r % 2 == 1 {
                    NSColor(white: 0.95, alpha: 1).setFill()
                    CGRect(x: 40, y: y, width: width - 40, height: rowHeight).fill()
                }
                NSColor(white: 0.9, alpha: 1).setFill()
                CGRect(x: 0, y: y, width: 40, height: rowHeight).fill()
                ("\(r + 1)" as NSString).draw(at: CGPoint(x: 6, y: y + 5), withAttributes: small)
                NSColor(white: 0.8, alpha: 1).setFill()
                CGRect(x: 0, y: y + rowHeight - 1, width: width, height: 1).fill()
                for x in stride(from: 40, to: width, by: 120) { CGRect(x: x, y: y, width: 1, height: rowHeight).fill() }
                if r < filled {
                    ("顧客\(r * 37 % 101)" as NSString).draw(at: CGPoint(x: 46, y: y + 5), withAttributes: small)
                    ("\(r * 7919 % 10007)" as NSString).draw(at: CGPoint(x: 290, y: y + 5), withAttributes: small)
                }
            }
        }
        return Page(image: image, viewHeight: viewHeight)
    }
}

private func gray(_ image: CGImage) -> [UInt8] {
    var g = [UInt8](repeating: 0, count: image.width * image.height)
    let ctx = CGContext(data: &g, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return g
}

/// 大きく違う画素の数。rows・columns で範囲を絞れる
private func differences(_ a: CGImage, _ b: CGImage, rowsA: Range<Int>, startB: Int, columns: Range<Int>) -> Int {
    let ga = gray(a), gb = gray(b)
    var n = 0
    for y in rowsA { for x in columns where abs(Int(ga[y * a.width + x]) - Int(gb[(y - rowsA.lowerBound + startB) * b.width + x])) > 8 { n += 1 } }
    return n
}

private func line(_ i: Int) -> String { "\(i * 7919 % 10007) 行目の内容 \(["りんご", "みかん", "ぶどう", "もも", "なし"][i * 31 % 5])・\(i * i % 977) 番" }

@Suite struct ScrollStitcherTests {
    private func check(_ page: Page, _ scrolls: [Int], _ stitcher: ScrollStitcher = ScrollStitcher()) throws -> CGImage {
        for s in scrolls { _ = stitcher.add(page.frame(s)) }
        let result = try #require(stitcher.compose())
        let end = scrolls.max()!
        #expect(result.height == page.viewHeight + end)
        #expect(stitcher.height == result.height)
        let body = page.viewHeight - page.header - page.footer + end
        #expect(differences(result, page.image, rowsA: page.header..<(page.header + body), startB: 0,
                            columns: page.sidebar..<Page.width) == 0)
        return result
    }

    @Test func plainPageIsIdentical() throws {
        let page = Page(height: 4000, viewHeight: 700, text: line)
        _ = try check(page, [0, 333, 701, 702, 1100, 1480, 1900, 2311, 2700, 3001, 3300])
    }

    @Test func fixedBarsAppearOnce() throws {
        let page = Page(height: 3000, viewHeight: 700, header: 80, footer: 50, text: line)
        let scrolls = [0, 300, 590, 800, 1200, 1500, 1900, 2200, page.maxScroll]
        let result = try check(page, scrolls)
        let last = page.frame(page.maxScroll)
        #expect(differences(result, last, rowsA: 0..<80, startB: 0, columns: 0..<Page.width) == 0)
        #expect(differences(result, last, rowsA: (result.height - 50)..<result.height, startB: 650, columns: 0..<Page.width) == 0)
    }

    @Test func fixedSidebarDoesNotDisturb() throws {
        let page = Page(height: 3000, viewHeight: 700, header: 60, sidebar: 200, text: line)
        _ = try check(page, [0, 250, 600, 1000, 1300, 1700, 2000])
    }

    @Test func blankAreasAndSparseText() throws {
        // 文字のまとまりのあいだに、大きな空白がある
        let page = Page(height: 4000, viewHeight: 700, header: 60, footer: 40) { $0 % 12 < 5 ? line($0) : nil }
        _ = try check(page, Array(stride(from: 0, through: 3000, by: 250)))
    }

    @Test func scrollingBackAddsNothing() throws {
        let page = Page(height: 3000, viewHeight: 700, header: 60, text: line)
        _ = try check(page, [0, 300, 600, 400, 100, 350, 640, 900, 1200, 1100])
    }

    @Test func tooFastIsLostAndRecoversAfterGoingBack() throws {
        let page = Page(height: 4000, viewHeight: 700, text: line)
        let s = ScrollStitcher()
        #expect(s.add(page.frame(0)) == .started)
        #expect(s.add(page.frame(300)) == .moved(300))
        #expect(s.add(page.frame(2500)) == .lost)
        #expect(s.add(page.frame(700)) == .moved(400))
        _ = try check(page, [1000], s)
        #expect(s.uncertainJoins == 0)
    }

    @Test func stillScreenAndCaretAreUnchanged() {
        let page = Page(height: 3000, viewHeight: 700, header: 60, text: line)
        let s = ScrollStitcher()
        _ = s.add(page.frame(500))
        #expect(s.add(page.frame(500)) == .unchanged)
        #expect(s.add(page.frame(500, caret: true)) == .unchanged)
    }

    @Test func repeatedRowsUseExpectedShift() {
        // どの行も同じ見た目なので、ずれは 37 の倍数のどれでもありうる
        let page = Page(height: 4000, viewHeight: 700) { _ in "同じ内容の行 同じ内容の行" }
        let s = ScrollStitcher()
        _ = s.add(page.frame(0))
        #expect(s.add(page.frame(380), expected: 372) == .moved(380))
        #expect(s.uncertainJoins == 1)
    }

    @Test func estimateIsUsedOnlyWhenAsked() {
        let page = Page(height: 4000, viewHeight: 700, text: line)
        let s = ScrollStitcher()
        _ = s.add(page.frame(0))
        #expect(s.add(page.frame(2000), expected: 400) == .lost)
        #expect(s.add(page.frame(2000), expected: 400, usesEstimate: true) == .moved(400))
        #expect(s.uncertainJoins == 1)
    }

    @Test func stopsAtMaxHeight() {
        let page = Page(height: 4000, viewHeight: 700, text: line)
        let s = ScrollStitcher(maxHeight: 1200)
        _ = s.add(page.frame(0))
        #expect(s.add(page.frame(400)) == .moved(400))
        #expect(s.add(page.frame(800)) == .full)
        #expect(s.compose()?.height == 1100)
    }

    /// 長い画像でも、分割の境目で行が欠けたり重なったりしない
    /// 自動スクロールと同じ止め方：空白が 1.5 画面分続いたら止める
    private func scrollUntilBlank(_ page: Page, step: Int) -> (ScrollStitcher, stoppedAt: Int?) {
        let stitcher = ScrollStitcher()
        for scroll in stride(from: 0, through: page.maxScroll, by: step) {
            _ = stitcher.add(page.frame(scroll))
            if stitcher.blankTail >= page.viewHeight * 3 / 2 { return (stitcher, scroll) }
        }
        return (stitcher, nil)
    }

    @Test func spreadsheetStopsAtBlankRowsAndTrims() throws {
        let page = Page.sheet(rows: 400, filled: 40, viewHeight: 500)
        let (stitcher, stoppedAt) = scrollUntilBlank(page, step: 300)
        let at = try #require(stoppedAt)
        #expect(at < 2000) // 9,600 px のページの最後までは行かない
        let result = try #require(stitcher.compose(trimsBlankTail: true))
        // 40 行目（y = 936〜960）の文字の下に、余白を少し残して切る
        #expect((955...1000).contains(result.height))
        #expect(differences(result, page.image, rowsA: 0..<result.height, startB: 0, columns: 0..<Page.width) == 0)
        // 切らなければ、撮った所まで全部
        #expect(try #require(stitcher.compose()).height == page.viewHeight + at)
    }

    @Test func blankGapsInTextDoNotStop() throws {
        let page = Page(height: 6000, viewHeight: 700, header: 60, footer: 40) { $0 % 12 < 5 ? line($0) : nil }
        let (stitcher, stoppedAt) = scrollUntilBlank(page, step: 350)
        #expect(stoppedAt == nil)
        #expect(stitcher.blankTail < 700)
    }

    @Test func fullSheetDoesNotStop() {
        let page = Page.sheet(rows: 300, filled: 300, viewHeight: 500)
        #expect(scrollUntilBlank(page, step: 300).stoppedAt == nil)
    }

    @Test func tallImageIsReadInTiles() async throws {
        let page = Page(height: 6000, viewHeight: 700) { "第\($0 + 1000)号 確認済み" }
        let lines = try await readText(page.image)
        let rows = stride(from: 10, to: 5970, by: 37).map { $0 }
        for (i, y) in rows.enumerated() {
            let hits = lines.filter { $0.box.midY > CGFloat(y) && $0.box.midY < CGFloat(y + 30) && $0.text.contains("\(i + 1000)") }
            #expect(hits.count == 1, "\(i) 行目")
        }
        #expect(Set(lines.map(\.id)).count == lines.count)
    }

    /// 等倍の大きな画面の小さい文字も読み落とさない（分割しないと、Vision は 1 行も返さないことがある）
    @Test func smallTextOnLargeScreen() async throws {
        let width = 2560, height = 1440
        let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        var points: [CGPoint] = []
        for (row, y) in stride(from: 20, to: height - 30, by: 26).enumerated() {
            for x in [20, 900, 1780] {
                (line(row * 3 + x) as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 13)])
                points.append(CGPoint(x: x + 40, y: height - y - 9))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let lines = try await readText(try #require(ctx.makeImage()), pixelsPerPoint: 1)
        let missed = points.filter { p in !lines.contains { $0.box.insetBy(dx: 0, dy: -3).contains(p) } }
        #expect(missed.isEmpty, "\(missed.count) / \(points.count)")
    }
}
