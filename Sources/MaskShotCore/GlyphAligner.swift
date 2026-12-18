import CoreGraphics
import CoreText
import Foundation

/// OCR が返す文字の位置を、画像に実際に描かれている文字に合わせて直す。
///
/// Vision の文字ごとの位置は、行によっては 1 文字分ほどまとめてずれる（「【」で始まる行、記号や空白をはさむ行など）。
/// そのまま使うとマスクの端から文字が見えてしまうので、文字の幅の見込みと、画像の縦の列ごとのインクの有無を
/// 突き合わせて、行全体でいちばんつじつまの合う割り当てを探す。
final class GlyphAligner {
    private let width: Int
    private let height: Int
    private let pixels: [UInt8]
    private var glyphs: [[Character: Glyph]] = [[:], [:]]

    /// 文字サイズを 1 としたときの、見込みの寸法
    private struct Glyph {
        var advance: Double
        var inkStart: Double
        var inkEnd: Double
        var inkWidth: Double { inkEnd - inkStart }
        /// 左から右への濃さの並び（平均が 1）。字形の見分けに使う
        var shape: [Double]
    }

    init?(image: CGImage) {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ok = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        width = w
        height = h
        pixels = data
    }

    /// 見込みの寸法をとる書体：通常と等幅（ターミナルやコードの画面）
    private static let fonts = [CTFontCreateUIFontForLanguage(.system, 100, "ja" as CFString)!,
                                CTFontCreateWithName("Menlo-Regular" as CFString, 100, nil)]

    private func glyph(_ ch: Character, _ style: Int) -> Glyph {
        if let g = glyphs[style][ch] { return g }
        let attributed = NSAttributedString(string: String(ch), attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): Self.fonts[style]])
        let line = CTLineCreateWithAttributedString(attributed)
        let advance = CTLineGetTypographicBounds(line, nil, nil, nil) / 100
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let g = ink.isNull || ink.width <= 0
            ? Glyph(advance: advance, inkStart: 0, inkEnd: advance, shape: [])
            : Glyph(advance: advance, inkStart: ink.minX / 100, inkEnd: ink.maxX / 100, shape: Self.shape(of: line, ink: ink))
        glyphs[style][ch] = g
        return g
    }

    private static let bins = 10

    private static func shape(of line: CTLine, ink: CGRect) -> [Double] {
        let w = Int(ink.width.rounded(.up)), h = 140
        guard w >= bins else { return [] }
        var gray = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &gray, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.textPosition = CGPoint(x: -ink.minX, y: 35)
        // CTLineDraw は文字色の指定がなければ黒で描くので、白い背景の上に描いて反転する
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        CTLineDraw(line, ctx)
        var sums = [0.0]
        for x in 0..<w { sums.append(sums.last! + (0..<h).reduce(0.0) { $0 + Double(255 - gray[$1 * w + x]) }) }
        return profile(sums, 0, w)
    }

    /// 累積和の区間 [a, b) を bins 個に分け、平均が 1 になるようにした濃さの並び
    private static func profile(_ sums: [Double], _ a: Int, _ b: Int) -> [Double] {
        let total = sums[b] - sums[a]
        guard total > 0 else { return [] }
        func at(_ p: Double) -> Double {
            let i = min(Int(p), b - 1)
            return sums[i] + (sums[i + 1] - sums[i]) * (p - Double(i))
        }
        let step = Double(b - a) / Double(bins)
        return (0..<bins).map { i in
            (at(Double(a) + step * Double(i + 1)) - at(Double(a) + step * Double(i))) / total * Double(bins)
        }
    }

    private static func difference(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == bins, b.count == bins else { return 0.5 }
        return min(1, zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) } / Double(bins))
    }

    // MARK: - インク

    /// 列ごとのインクの量。背景色が途中で変わっても、下線があっても使えるよう、列の中での濃淡の差で測る
    private func inkProfile(x0: Int, x1: Int, y0: Int, y1: Int) -> [Double] {
        var result = [Double](repeating: 0, count: x1 - x0)
        var column = [UInt8](repeating: 0, count: y1 - y0)
        for x in x0..<x1 {
            var best = 0
            for channel in 0..<3 {
                for y in y0..<y1 { column[y - y0] = pixels[(y * width + x) * 4 + channel] }
                let median = Int(column.sorted()[column.count / 2])
                best = max(best, column.reduce(0) { $0 + abs(Int($1) - median) })
            }
            result[x - x0] = Double(best)
        }
        return result
    }

    /// 行の矩形を、上下に続いている文字の画素まで広げる。
    /// Vision の行の矩形は、ときどき文字より低く（行の高さ 19px に 13px など）返り、そのままでは文字の上下が見えてしまう
    func verticallyFitted(_ box: CGRect) -> CGRect {
        let x0 = max(0, Int(box.minX)), x1 = min(width, Int(box.maxX.rounded(.up)))
        let y0 = max(0, Int(box.minY)), y1 = min(height, Int(box.maxY.rounded(.up)))
        guard x1 - x0 > 2, y1 - y0 > 2 else { return box }
        // 背景色：行の中でいちばん多い色に近い、各色の中央値
        var background = [Int](repeating: 0, count: 3)
        for channel in 0..<3 {
            var values: [UInt8] = []
            values.reserveCapacity((x1 - x0) * (y1 - y0))
            for y in y0..<y1 { for x in x0..<x1 { values.append(pixels[(y * width + x) * 4 + channel]) } }
            values.sort()
            background[channel] = Int(values[values.count / 2])
        }
        func hasInk(_ y: Int) -> Bool {
            var count = 0
            for x in x0..<x1 {
                let i = (y * width + x) * 4
                if (0..<3).contains(where: { abs(Int(pixels[i + $0]) - background[$0]) > 48 }) {
                    count += 1
                    if count >= 2 { return true }
                }
            }
            return false
        }
        let reach = max(2, (y1 - y0) / 2)
        var top = y0, bottom = y1
        while top > max(0, y0 - reach), hasInk(top - 1) { top -= 1 }
        while bottom < min(height, y1 + reach), hasInk(bottom) { bottom += 1 }
        let minY = min(box.minY, CGFloat(top)), maxY = max(box.maxY, CGFloat(bottom))
        return CGRect(x: box.minX, y: minY, width: box.width, height: maxY - minY)
    }

    // MARK: - 割り当て

    /// 文字ごとの矩形（`Array(text)` と同じ並び、空白は nil）。自信がなければ nil を返す
    func align(text: String, box: CGRect, charBoxes: [CGRect?]) -> [CGRect?]? {
        // 英数字の幅は等幅かどうかで大きく変わるので、両方で試して、よく合うほうを採る
        let styles = text.filter { $0.isASCII && !$0.isWhitespace }.count >= 4 ? [0, 1] : [0]
        return styles.compactMap { align(text: text, box: box, charBoxes: charBoxes, style: $0) }
            .min { $0.cost < $1.cost }?.boxes
    }

    private func align(text: String, box: CGRect, charBoxes: [CGRect?], style: Int) -> (boxes: [CGRect?], cost: Double)? {
        let chars = Array(text)
        let items = chars.indices.filter { !chars[$0].isWhitespace && charBoxes[$0] != nil }
        guard items.count >= 2, items.count == chars.filter({ !$0.isWhitespace }).count else { return nil }
        let shapes = items.map { glyph(chars[$0], style) }
        let vision = items.map { Double(charBoxes[$0]!.midX) }

        // 見込みの並び（文字サイズ 1）
        var pen = 0.0
        var origins: [Double] = []
        for ch in chars {
            if !ch.isWhitespace { origins.append(pen) }
            pen += glyph(ch, style).advance
        }
        // 文字サイズ：隣り合う文字の間隔は、全体がずれていても正しいことが多い
        let ratios = (1..<items.count).compactMap { i -> Double? in
            let expected = origins[i] + shapes[i].advance / 2 - origins[i - 1] - shapes[i - 1].advance / 2
            let ratio = (vision[i] - vision[i - 1]) / expected
            return ratio > 0 ? ratio : nil
        }.sorted()
        guard !ratios.isEmpty else { return nil }
        let em = ratios[ratios.count / 2]
        guard em >= 6, em < Double(box.height) * 2.5 else { return nil }

        let x0 = max(0, Int(Double(box.minX) - em * 0.8)), x1 = min(width, Int((Double(box.maxX) + em * 0.8).rounded(.up)))
        let y0 = max(0, Int(box.minY)), y1 = min(height, Int(box.maxY.rounded(.up)))
        guard x1 - x0 > 4, y1 - y0 > 4 else { return nil }
        let raw = inkProfile(x0: x0, x1: x1, y0: y0, y1: y1)
        let strong = raw.sorted()[raw.count * 9 / 10]
        guard strong > 0 else { return nil }
        // 下線などで全体に乗っている分を引く
        let reach = max(2, Int(em * 0.75))
        let ink = raw.indices.map { i -> Double in
            let base = raw[max(0, i - reach)...min(raw.count - 1, i + reach)].min()!
            return (raw[i] - min(base, strong * 0.35)) / strong
        }
        let threshold = 0.06

        // 区切りの候補：インクの始まりと終わり、つながった文字の間の薄いところ
        var starts: [Int] = [], ends: [Int] = [] // ends は終わりの次の列
        for x in ink.indices {
            let on = ink[x] > threshold
            let before = x > 0 && ink[x - 1] > threshold, after = x + 1 < ink.count && ink[x + 1] > threshold
            guard on else { continue }
            if !before { starts.append(x) }
            if !after { ends.append(x + 1) }
            if before, after, ink[x] <= ink[x - 1], ink[x] <= ink[x + 1], ink[x] < 0.7 {
                starts.append(x)
                ends.append(x)
            }
        }
        guard !starts.isEmpty else { return nil }
        // 区間内のインクのある列の数
        var count = [0]
        for v in ink { count.append(count.last! + (v > threshold ? 1 : 0)) }
        var sums = [0.0]
        for v in ink { sums.append(sums.last! + max(0, v)) }
        var profiles: [Int: [Double]] = [:]
        func segment(_ s: Int, _ e: Int) -> [Double] {
            let key = s * ink.count * 2 + e
            if let p = profiles[key] { return p }
            let p = Self.profile(sums, s, e)
            profiles[key] = p
            return p
        }
        func cut(_ x: Int) -> Double {
            x > 0 && x < ink.count && ink[x - 1] > threshold && ink[x] > threshold ? 0.1 + ink[x] * 0.5 : 0
        }
        let boxStart = Int(Double(box.minX)) - x0, boxEnd = Int(Double(box.maxX)) - x0
        /// どの文字にも割り当てなかったインク。行の外にある分（アイコンなど）は数えない
        func skipped(_ a: Int, _ b: Int) -> Double {
            let lo = max(a, boxStart), hi = min(b, boxEnd)
            return hi > lo ? Double(count[hi] - count[lo]) / em * 1.5 : 0
        }

        struct Node { var start: Int; var end: Int; var cost: Double; var previous: Int }
        var table: [[Node]] = []
        for i in items.indices {
            let shape = shapes[i]
            let expectedGap = i == 0 ? 0 : origins[i] + shape.inkStart - origins[i - 1] - shapes[i - 1].inkEnd
            // 英数字は書体による形の違いが大きいので、あまり当てにしない
            let shapeWeight = chars[items[i]].isASCII ? 0.15 : 0.5
            var nodes: [Node] = []
            let center = vision[i] - Double(x0)
            for s in starts where Double(s) > center - em * 3 && Double(s) < center + em * 2.5 {
                // この位置から始めるときの、いちばんよい直前の文字
                var bestCost = Double.infinity, bestIndex = -1
                if i == 0 {
                    bestCost = skipped(0, s)
                } else {
                    for (k, p) in table[i - 1].enumerated() where p.end <= s {
                        let gap = Double(s - p.end) / em - expectedGap
                        let cost = p.cost + skipped(p.end, s) + min(abs(gap) * 0.5, 0.6)
                        if cost < bestCost { bestCost = cost; bestIndex = k }
                    }
                }
                guard bestCost < .infinity else { continue }
                for e in ends where e > s && Double(e - s) < em * 1.7 {
                    let w = Double(e - s) / em
                    let mid = Double(s + e) / 2 - (shape.inkStart + shape.inkEnd - shape.advance) / 2 * em
                    let cost = bestCost + min(abs(w - shape.inkWidth) * 1.5, 2) + cut(s) * 0.5 + cut(e) * 0.5
                        + min(abs(mid - center) / em, 1.5) * 0.12
                        + (Double(e - s) >= 4 ? Self.difference(shape.shape, segment(s, e)) * shapeWeight : 0.1)
                    nodes.append(Node(start: s, end: e, cost: cost, previous: bestIndex))
                }
            }
            guard !nodes.isEmpty else { return nil }
            table.append(nodes)
        }
        let last = table.count - 1
        guard var k = table[last].indices.min(by: {
            table[last][$0].cost + skipped(table[last][$0].end, ink.count) < table[last][$1].cost + skipped(table[last][$1].end, ink.count)
        }), table[last][k].cost / Double(items.count) < 0.75 else { return nil }
        let cost = table[last][k].cost + skipped(table[last][k].end, ink.count)
        var spans = [(start: Int, end: Int)](repeating: (0, 0), count: items.count)
        for i in stride(from: last, through: 0, by: -1) {
            spans[i] = (table[i][k].start, table[i][k].end)
            k = table[i][k].previous
        }

        // OCR が読み落とした文字は、両隣の文字の一部として扱う（どちらを隠しても見えなくなるように）
        let near = max(1, Int(em * 0.35))
        func grow(_ from: Int, to limit: Int, step: Int) -> Int {
            var edge = from, x = from, blank = 0
            while x != limit, blank <= near, abs(x - from) < Int(em * 1.5) {
                if ink[step > 0 ? x : x - 1] > threshold { blank = 0; edge = x + step } else { blank += 1 }
                x += step
            }
            return edge
        }
        /// 見込みより 1 文字近く幅が広ければ、読み落とした文字を抱え込んでいる。その分は反対側の隣の文字にも含める
        func excess(_ i: Int) -> Int {
            let extra = Double(spans[i].end - spans[i].start) - shapes[i].inkWidth * em
            return extra > em * 0.5 ? Int(extra) : 0
        }
        var result = [CGRect?](repeating: nil, count: chars.count)
        for i in items.indices {
            let before = i == 0 ? max(0, min(boxStart, spans[0].start)) : spans[i - 1].end - excess(i - 1)
            let after = i == last ? min(ink.count, max(boxEnd, spans[i].end)) : spans[i + 1].start + excess(i + 1)
            let s = grow(spans[i].start, to: before, step: -1), e = grow(spans[i].end, to: after, step: 1)
            let original = charBoxes[items[i]]!
            result[items[i]] = CGRect(x: CGFloat(x0 + s), y: original.minY, width: CGFloat(e - s), height: original.height)
        }
        return (result, cost)
    }
}
