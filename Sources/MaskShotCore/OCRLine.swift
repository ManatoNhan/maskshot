import CoreGraphics
import Foundation

/// OCR で読み取った 1 行。座標は画像のピクセル・左上原点。
public struct OCRLine: Equatable, Sendable {
    public var id: Int
    public var text: String
    public var box: CGRect
    /// 1 文字ずつの位置（`Array(text)` と同じ並び）。取れなかった文字（空白など）は nil
    public var charBoxes: [CGRect?]
    /// OCR の確信度（0〜1）。低い行は、向きを取り違えた文字化けのことがある
    public var confidence: Float

    public init(id: Int, text: String, box: CGRect, charBoxes: [CGRect?], confidence: Float = 1) {
        self.id = id
        self.text = text
        self.box = box
        self.confidence = confidence
        self.charBoxes = charBoxes.count == text.count ? charBoxes : Array(repeating: nil, count: text.count)
    }

    /// 文字の範囲（Character の位置）を覆う矩形。位置が 1 文字も取れなければ nil
    public func rect(forCharacters range: Range<Int>) -> CGRect? {
        let lower = max(0, range.lowerBound), upper = min(charBoxes.count, range.upperBound)
        guard lower < upper else { return nil }
        let boxes = charBoxes[lower..<upper].compactMap { $0 }
        guard var union = boxes.first else { return nil }
        for b in boxes.dropFirst() { union = union.union(b) }
        // 文字ごとの位置は、上下が実際の文字より小さく返ることがある（行の高さ 19px に 13px など）。
        // 上下は行全体に合わせ、文字の上下がはみ出さないようにする
        let top = min(union.minY, box.minY), bottom = max(union.maxY, box.maxY)
        return CGRect(x: union.minX, y: top, width: union.width, height: bottom - top)
    }

    public func translated(by d: CGVector) -> OCRLine {
        OCRLine(id: id, text: text, box: box.offsetBy(dx: d.dx, dy: d.dy),
                charBoxes: charBoxes.map { $0?.offsetBy(dx: d.dx, dy: d.dy) })
    }
}

public extension String {
    /// NSRange（UTF-16）を Character の位置の範囲に直す
    func characterRange(from nsRange: NSRange) -> Range<Int>? {
        guard let r = Range(nsRange, in: self) else { return nil }
        let lower = distance(from: startIndex, to: r.lowerBound)
        let upper = distance(from: startIndex, to: r.upperBound)
        return lower..<upper
    }
}
