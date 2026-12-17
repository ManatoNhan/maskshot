import CoreGraphics
import Foundation

/// 検出結果をマスク候補（画像上の矩形）にする。
public enum CandidateBuilder {
    /// 部分文字列の矩形に足す余白（px）
    public static let padding: CGFloat = 2

    public static func build(
        findings: [Finding],
        lines: [OCRLine],
        imageSize: CGSize,
        color: RGBAColor = .black
    ) -> [EditorLayer] {
        let byID = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let bounds = CGRect(origin: .zero, size: imageSize)
        var layers: [EditorLayer] = []
        for finding in findings {
            guard let line = byID[finding.lineID] else { continue }
            // 部分文字列の位置が取れなければ、行全体を覆う（隠しすぎる側に倒す）
            let base = line.rect(forCharacters: includingEllipsis(finding.range, in: line.text)) ?? line.box
            let rect = base.insetBy(dx: -padding, dy: -padding).intersection(bounds)
            guard !rect.isNull, rect.width > 0, rect.height > 0 else { continue }
            let candidate = MaskCandidate(rect: rect, category: finding.category, confidence: finding.confidence,
                                          source: finding.source, text: finding.text, color: color)
            layers.append(EditorLayer(content: .candidate(candidate)))
        }
        return layers
    }

    /// 「山田太…」のように途中で切れた表示は、「…」も隠す（「…」との境目は OCR の位置が不確かなため）
    static func includingEllipsis(_ range: Range<Int>, in text: String) -> Range<Int> {
        let rest = text.dropFirst(range.upperBound)
        return !rest.isEmpty && rest.allSatisfy({ ".…・･。、".contains($0) }) ? range.lowerBound..<text.count : range
    }
}

/// マスクツールで文字の上をドラッグしたとき、OCR の文字単位に合わせる。
public enum TextSnapper {
    /// 矩形に中心が入っている文字（手で置いたマスクの下の文字を辞書に登録するのに使う）
    public static func text(in rect: CGRect, lines: [OCRLine]) -> String {
        lines.compactMap { line -> String? in
            let chars = Array(line.text)
            let hit = line.charBoxes.indices.filter { i in
                line.charBoxes[i].map { rect.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? false
            }
            guard let first = hit.first, let last = hit.last else { return nil }
            return String(chars[first...last])
        }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// ドラッグ範囲にかかる文字（横方向の中心が範囲内で、縦に重なるもの）を覆う矩形
    public static func snap(_ drag: CGRect, lines: [OCRLine], padding: CGFloat = CandidateBuilder.padding) -> CGRect? {
        var union: CGRect?
        for line in lines where line.box.insetBy(dx: -1, dy: -1).intersects(drag) || drag.height == 0 {
            for case let box? in line.charBoxes {
                let verticalOverlap = min(box.maxY, drag.maxY) - max(box.minY, drag.minY)
                guard verticalOverlap >= 0, box.midX >= drag.minX, box.midX <= drag.maxX else { continue }
                union = union.map { $0.union(box) } ?? box
            }
        }
        return union?.insetBy(dx: -padding, dy: -padding)
    }
}
