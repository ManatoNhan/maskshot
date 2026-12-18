import CoreGraphics
import Foundation
import Vision

/// Vision の OCR。行ごとに文字列と、1 文字ずつの位置を返す。
public enum TextRecognizer {
    public static func makeRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ja-JP", "en-US"]
        request.usesLanguageCorrection = true
        return request
    }

    /// Vision は大きな画像を内部で縮めるため、文字が小さいと何十行も読み落とす。
    /// この大きさ（Retina のピクセル）までに切れば、実測では読み落とさなかった
    static let tileSize = CGSize(width: 1600, height: 1200)
    /// 境目の行・語がどちらかには全部入るよう、重ねて切る
    static let tileOverlap = CGSize(width: 320, height: 160)

    /// - Parameter pixelsPerPoint: 画面の倍率。等倍の画面の文字は小さいので、拡大しても読む
    public static func recognize(_ image: CGImage, pixelsPerPoint: CGFloat = 2) throws -> [OCRLine] {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        // 2 回目の倍率。macOS 27.3 の Vision は、画像全体を一度に読むと行を丸ごと飛ばすことがあり、
        // 読み方（大きさ・切り方）を変えると読めるので、高解像度の画面でも少し拡大して読み直す
        let zoom: CGFloat = pixelsPerPoint < 1.5 ? 2 : 1.5

        // 1 回目：行が左右に切れないよう、横幅いっぱいで読む
        var tiles: [(rect: CGRect, zoom: CGFloat)] = strips(height, length: tileSize.height, overlap: tileOverlap.height).map {
            (CGRect(x: 0, y: $0.lowerBound, width: width, height: $0.upperBound - $0.lowerBound), 1)
        }
        // 2 回目：細かく切って読み、1 回目に読めていなかった行だけを足す
        let tile = CGSize(width: tileSize.width / zoom, height: tileSize.height / zoom)
        let overlap = CGSize(width: tileOverlap.width / zoom, height: tileOverlap.height / zoom)
        for r in strips(height, length: tile.height, overlap: overlap.height) {
            for c in strips(width, length: tile.width, overlap: overlap.width) {
                tiles.append((CGRect(x: c.lowerBound, y: r.lowerBound,
                                     width: c.upperBound - c.lowerBound, height: r.upperBound - r.lowerBound), zoom))
            }
        }
        var lines: [OCRLine] = []
        // Vision の中で順番待ちになり、並列にしても 1 割しか縮まなかったので、順に読む
        for t in tiles { add(try recognizeTile(image, t.rect, zoom: t.zoom), to: &lines) }
        lines = try reread(lines, in: image)
        return lines.enumerated().map {
            OCRLine(id: $0.offset, text: $0.element.text, box: $0.element.box, charBoxes: $0.element.charBoxes,
                    confidence: $0.element.confidence)
        }
    }

    /// 0..<total を、length ずつ overlap だけ重ねて切る。少しはみ出すだけなら切らない
    static func strips(_ total: CGFloat, length: CGFloat, overlap: CGFloat) -> [Range<CGFloat>] {
        guard total > length * 1.15 else { return [0..<max(total, 1)] }
        let count = ((total - overlap) / (length - overlap)).rounded(.up)
        let step = ((total - length) / (count - 1))
        return (0..<Int(count)).map {
            let start = (CGFloat($0) * step).rounded(.down)
            return start..<min(total, start + length)
        }
    }

    /// まだ読めていない行だけを加える。前に切れ端だけ読めていた行は、全体が読めたものに置き換える。
    /// 迷うときは両方残す（同じ文字を 2 回読んでも、隠れる範囲は変わらない）
    static func add(_ new: [OCRLine], to lines: inout [OCRLine]) {
        /// a の幅のうち b と重なっている長さ
        func shared(_ a: OCRLine, _ b: OCRLine) -> CGFloat {
            let o = a.box.intersection(b.box)
            return !o.isNull && o.height > min(a.box.height, b.box.height) * 0.6 ? o.width : 0
        }
        var known = lines
        var added: [OCRLine] = []
        for line in new {
            let overlapping = known.filter { shared(line, $0) > 0 }
            let covered = overlapping.reduce(0) { $0 + shared(line, $1) }
            if covered >= line.box.width * 0.85 {
                // 前に読んだものが怪しい（向きを取り違えた文字化けなど）なら、確かに読めたほうに置き換える
                guard line.confidence >= Self.trusted, overlapping.allSatisfy({ $0.confidence <= Self.doubtful }) else { continue }
                known.removeAll { shared($0, line) >= $0.box.width * 0.5 }
                added.append(line)
                continue
            }
            known.removeAll { shared($0, line) >= $0.box.width * 0.97 && $0.text.count <= line.text.count }
            added.append(line)
        }
        lines = known + added
    }

    /// これ以下の確信度の行は読み直す。macOS 27.3 の Vision は、表の行をときどき上下逆に読んで
    /// 文字化けさせ、そのとき確信度が 0.5 以下になる
    static let doubtful: Float = 0.5
    /// 置き換えに使ってよい確信度
    static let trusted: Float = 0.9

    /// 確信度の低い行を、その部分だけ切り出して拡大して読み直す。確かに読めたときだけ置き換える。
    /// 1 行ずつ読むと時間がかかるので、切り出した行を 1 枚（タイルの大きさまで）に並べて貼り、まとめて読む
    static func reread(_ lines: [OCRLine], in image: CGImage) throws -> [OCRLine] {
        struct Slot { let index: Int; let source: CGRect; let zoom: CGFloat; var place: CGRect = .zero }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let gap: CGFloat = 16
        var slots: [Slot] = []
        for (i, line) in lines.enumerated() where line.confidence <= doubtful {
            let pad = line.box.height
            let source = line.box.insetBy(dx: -pad, dy: -pad * 0.6).integral.intersection(bounds)
            // 文字の高さが 40px ほどになるように拡大する。タイルに入りきらない長い行は倍率を下げる
            var zoom = min(4, max(2, (40 / max(line.box.height, 1)).rounded()))
            zoom = min(zoom, (tileSize.width - 2 * gap) / max(source.width, 1))
            guard !source.isEmpty, zoom >= 1 else { continue }
            slots.append(Slot(index: i, source: source, zoom: zoom))
        }
        guard !slots.isEmpty else { return lines }

        // 棚に並べるように詰める
        var sheets: [[Slot]] = [[]]
        var x = gap, y = gap, shelf: CGFloat = 0
        for var slot in slots {
            let w = (slot.source.width * slot.zoom).rounded(.up), h = (slot.source.height * slot.zoom).rounded(.up)
            if x + w + gap > tileSize.width { x = gap; y += shelf + gap; shelf = 0 }
            if y + h + gap > tileSize.height { sheets.append([]); x = gap; y = gap; shelf = 0 }
            slot.place = CGRect(x: x, y: y, width: w, height: h)
            sheets[sheets.count - 1].append(slot)
            x += w + gap
            shelf = max(shelf, h)
        }

        var replaced: [Int: [OCRLine]] = [:]
        for sheet in sheets where !sheet.isEmpty {
            let width = Int(sheet.map(\.place.maxX).max()! + gap), height = Int(sheet.map(\.place.maxY).max()! + gap)
            guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.interpolationQuality = .high
            for slot in sheet {
                guard let part = image.cropping(to: slot.source) else { continue }
                ctx.draw(part, in: CGRect(x: slot.place.minX, y: CGFloat(height) - slot.place.maxY,
                                          width: slot.place.width, height: slot.place.height))
            }
            guard let canvas = ctx.makeImage() else { continue }
            for found in try autoreleasepool(invoking: { try recognizeWhole(canvas) }) {
                let center = CGPoint(x: found.box.midX, y: found.box.midY)
                guard let slot = sheet.first(where: { $0.place.contains(center) }) else { continue }
                func back(_ b: CGRect) -> CGRect {
                    CGRect(x: slot.source.minX + (b.minX - slot.place.minX) / slot.zoom,
                           y: slot.source.minY + (b.minY - slot.place.minY) / slot.zoom,
                           width: b.width / slot.zoom, height: b.height / slot.zoom)
                }
                let line = OCRLine(id: 0, text: found.text, box: back(found.box), charBoxes: found.charBoxes.map { $0.map(back) },
                                   confidence: found.confidence)
                // 切り出しに入った上下の行は使わない
                let original = lines[slot.index].box
                guard line.box.midY > original.minY, line.box.midY < original.maxY else { continue }
                replaced[slot.index, default: []].append(line)
            }
        }

        var result: [OCRLine] = []
        var additions: [OCRLine] = []
        for (i, line) in lines.enumerated() {
            if let found = replaced[i], !found.isEmpty,
               found.allSatisfy({ $0.confidence >= trusted && $0.confidence > line.confidence })
                // 日本語では使わない字（簡体字など）が混じるのは、逆さに読んだ文字化け。読み直しが日本語として読めれば置き換える
                || (looksGarbled(line.text) && found.allSatisfy { !looksGarbled($0.text) && $0.confidence >= line.confidence }) {
                additions += found
            } else {
                result.append(line)
            }
        }
        return result + additions
    }

    /// Shift_JIS で表せない字を含むか。日本語の画面では、逆さに読んだ文字化けのしるしになる
    static func looksGarbled(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value >= 0x3000 && $0.value < 0xFF00 } && text.data(using: .shiftJIS) == nil
    }

    private static func recognizeTile(_ image: CGImage, _ rect: CGRect, zoom: CGFloat) throws -> [OCRLine] {
        if zoom == 1, rect.width >= CGFloat(image.width), rect.height >= CGFloat(image.height) { return try recognizeWhole(image) }
        return try autoreleasepool {
            guard var tile = image.cropping(to: rect) else { return [] }
            if zoom > 1 { tile = enlarge(tile, by: zoom) ?? tile }
            let scale = CGFloat(tile.width) / rect.width
            func back(_ b: CGRect) -> CGRect {
                CGRect(x: rect.minX + b.minX / scale, y: rect.minY + b.minY / scale, width: b.width / scale, height: b.height / scale)
            }
            // 切れ目に触れている行は、文字の上か下が切れている。切り方を重ねてあるので、隣の切れ端で全体が読める
            let cutTop = rect.minY > 0, cutBottom = rect.maxY < CGFloat(image.height)
            let edge = CGFloat(tile.height) - 1
            return try recognizeWhole(tile).filter {
                !(cutTop && $0.box.minY <= 1) && !(cutBottom && $0.box.maxY >= edge)
            }.map {
                OCRLine(id: $0.id, text: $0.text, box: back($0.box), charBoxes: $0.charBoxes.map { $0.map(back) },
                        confidence: $0.confidence)
            }
        }
    }

    private static func enlarge(_ image: CGImage, by zoom: CGFloat) -> CGImage? {
        let w = Int(CGFloat(image.width) * zoom), h = Int(CGFloat(image.height) * zoom)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private static func recognizeWhole(_ image: CGImage) throws -> [OCRLine] {
        let request = makeRequest()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let width = CGFloat(image.width), height = CGFloat(image.height)

        // Vision の座標（0〜1・左下原点）を画像のピクセル・左上原点に直す
        func toPixels(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * width, y: (1 - r.maxY) * height, width: r.width * width, height: r.height * height)
        }

        let aligner = GlyphAligner(image: image)
        var lines: [OCRLine] = []
        for (index, observation) in (request.results ?? []).enumerated() {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            var charBoxes: [CGRect?] = []
            charBoxes.reserveCapacity(text.count)
            for i in text.indices {
                let ch = text[i]
                if ch.isWhitespace {
                    charBoxes.append(nil)
                    continue
                }
                let box = try? candidate.boundingBox(for: i..<text.index(after: i))
                charBoxes.append(box.map { toPixels($0.boundingBox) })
            }
            let ocrBox = toPixels(observation.boundingBox)
            let box = aligner?.verticallyFitted(ocrBox) ?? ocrBox
            let aligned = aligner?.align(text: text, box: box, charBoxes: charBoxes)
            lines.append(OCRLine(id: index, text: text, box: box, charBoxes: aligned ?? charBoxes.map {
                // 位置を確かめられなかった行は、ずれていても文字が見えないよう横に広げる
                $0?.insetBy(dx: -box.height * 0.4, dy: 0)
            }, confidence: observation.confidence))
        }
        return lines
    }

    /// 起動時に一度だけ呼び、OCR のモデルを読み込んでおく（初回の撮影を速くする）
    public static func warmUp() {
        guard let ctx = CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
        guard let image = ctx.makeImage() else { return }
        _ = try? recognize(image)
    }
}
