import AppKit
import CoreText
import MaskShotCore

/// ダミーの画面を描き、画像と正解を同時に作る。
///
/// 文字列の中の `{person|山田太郎}` が隠すべき部分、`{?|営業部}` がどちらでもよい部分。
final class FixtureRenderer {
    let width: Int, height: Int, scale: CGFloat
    private let ctx: CGContext
    private var items: [Fixture.Item] = []
    var foreground = NSColor(white: 0.13, alpha: 1)

    init(width: CGFloat, height: CGFloat, scale: CGFloat, background: NSColor = .white) {
        self.width = Int(width * scale)
        self.height = Int(height * scale)
        self.scale = scale
        ctx = CGContext(data: nil, width: self.width, height: self.height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(background.usingColorSpace(.sRGB)!.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: self.width, height: self.height))
    }

    func fill(_ rect: CGRect, _ color: NSColor) {
        ctx.setFillColor(color.usingColorSpace(.sRGB)!.cgColor)
        ctx.fill(CGRect(x: rect.minX * scale, y: CGFloat(height) - rect.maxY * scale, width: rect.width * scale, height: rect.height * scale))
    }

    func line(_ y: CGFloat, from x0: CGFloat, to x1: CGFloat) {
        fill(CGRect(x: x0, y: y, width: x1 - x0, height: 1), NSColor(white: 0.85, alpha: 1))
    }

    /// y は文字の上端
    func text(_ markup: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 14, font name: String? = nil, bold: Bool = false,
              color: NSColor? = nil) {
        let (plain, marks) = Self.parse(markup)
        let font = name.flatMap { NSFont(name: $0, size: size * scale) } ?? .systemFont(ofSize: size * scale, weight: bold ? .bold : .regular)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: plain, attributes: [
            .font: font, .foregroundColor: (color ?? foreground).usingColorSpace(.sRGB)!]))
        let baseline = y * scale + font.ascender
        let origin = CGPoint(x: x * scale, y: CGFloat(height) - baseline)
        ctx.textPosition = origin
        CTLineDraw(line, ctx)

        for (range, category) in marks {
            // 描かれた字形の左右の端
            var left = CGFloat.infinity, right = -CGFloat.infinity
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let n = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: n), positions = [CGPoint](repeating: .zero, count: n)
                var indices = [CFIndex](repeating: 0, count: n), bounds = [CGRect](repeating: .zero, count: n)
                CTRunGetGlyphs(run, CFRange(), &glyphs)
                CTRunGetPositions(run, CFRange(), &positions)
                CTRunGetStringIndices(run, CFRange(), &indices)
                let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String] as! CTFont
                CTFontGetBoundingRectsForGlyphs(runFont, .horizontal, &glyphs, &bounds, n)
                for i in 0..<n where range.contains(indices[i]) && bounds[i].width > 0 {
                    left = min(left, origin.x + positions[i].x + bounds[i].minX)
                    right = max(right, origin.x + positions[i].x + bounds[i].maxX)
                }
            }
            guard left < right else { continue }
            let text = (plain as NSString).substring(with: NSRange(range))
            func round1(_ v: CGFloat) -> Double { (Double(v) * 10).rounded() / 10 }
            items.append(.init(text: text, category: category, x: round1(left), y: round1(baseline - font.capHeight * 1.1),
                               width: round1(right - left), height: round1(font.capHeight * 1.2)))
        }
    }

    static func parse(_ markup: String) -> (String, [(Range<Int>, CandidateCategory?)]) {
        var plain = "", marks: [(Range<Int>, CandidateCategory?)] = []
        var rest = Substring(markup)
        while let open = rest.firstIndex(of: "{"), let bar = rest[open...].firstIndex(of: "|"), let close = rest[bar...].firstIndex(of: "}") {
            plain += rest[..<open]
            let start = plain.utf16.count
            plain += rest[rest.index(after: bar)..<close]
            let key = String(rest[rest.index(after: open)..<bar])
            let category = CandidateCategory(rawValue: key)
            precondition(category != nil || key == "?", "カテゴリの書き間違い：\(key)")
            marks.append((start..<plain.utf16.count, category))
            rest = rest[rest.index(after: close)...]
        }
        return (plain + rest, marks)
    }

    func write(_ name: String, title: String, to directory: URL) throws {
        let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: directory.appendingPathComponent("\(name).png"))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(Fixture(title: title, items: items)).write(to: directory.appendingPathComponent("\(name).json"))
    }
}
