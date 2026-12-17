import Accelerate
import CoreGraphics

/// スクロール中の 1 フレームを、位置合わせ用に横方向だけ縮めた明るさの表。
///
/// 縦はピクセルのまま残すので、ずれ幅は 1 ピクセル単位で求まる。
struct FrameSignature {
    static let bins = 96
    static let coarseBins = 24

    let height: Int
    /// 明るさ（行 × bins）
    let values: [Float]

    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        guard width >= Self.bins, height > 1 else { return nil }
        var gray = [UInt8](repeating: 0, count: width * height)
        let drawn = gray.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        var values = [Float](repeating: 0, count: height * Self.bins)
        var row = [Float](repeating: 0, count: width)
        gray.withUnsafeBufferPointer { g in
            for y in 0..<height {
                vDSP_vfltu8(g.baseAddress! + y * width, 1, &row, 1, vDSP_Length(width))
                for b in 0..<Self.bins {
                    let x0 = b * width / Self.bins, x1 = (b + 1) * width / Self.bins
                    var mean: Float = 0
                    row.withUnsafeBufferPointer { vDSP_meanv($0.baseAddress! + x0, 1, &mean, vDSP_Length(x1 - x0)) }
                    values[y * Self.bins + b] = mean
                }
            }
        }
        self.height = height
        self.values = values
    }

    /// 行 y（1 以上）に、文字などの中身があるか。
    ///
    /// すぐ上の行との明るさの差で見る。次のものは中身に数えない：
    /// - 罫線や色の帯の縁（差の付いた所がひと続きで、どこも同じくらいの差）
    /// - 左端の帯（表計算の行番号の列。行ごとに番号が変わる）と右端の帯（スクロールバー）
    func hasContent(row y: Int) -> Bool {
        guard y >= 1, y < height else { return false }
        let bins = Self.bins
        let first = bins * 8 / 100, last = bins - bins * 4 / 100
        var active: [(bin: Int, change: Float)] = []
        for b in first..<last {
            let change = abs(values[y * bins + b] - values[(y - 1) * bins + b])
            if change > Self.contentChange { active.append((b, change)) }
        }
        guard let lowest = active.map(\.change).min(), let highest = active.map(\.change).max() else { return false }
        let contiguous = active.last!.bin - active.first!.bin + 1 == active.count
        let lineLike = contiguous && highest - lowest < Self.contentChange * 2 && active.count >= 3
        return !lineLike
    }

    /// 中身とみなす明るさの差（0〜255）
    private static let contentChange: Float = 4

    /// 2 つのフレームのずれ
    enum Match: Equatable {
        /// 画面が動いていない
        case unchanged
        /// shift：下へスクロールした量（ピクセル）。ambiguous：同じ見た目の繰り返しなどで、ほかの候補もありえた
        case moved(shift: Int, ambiguous: Bool, staticBottom: Int)
        /// 重なりが見つからない
        case lost
    }

    /// 同じ位置のままで変わっていないとみなす明るさの差
    private static let still: Float = 1.5
    /// 重なりの差がこの割合までなら一致とみなす。
    /// 実測では、正しい重なりは 0.001 以下、似た行が並ぶだけの間違った重なりは 0.18 以上
    private static let acceptable: Float = 0.1

    /// 前のフレーム（self）から next への、縦のずれを求める。
    ///
    /// 上下の行の明るさの差（文字や罫線の縁）だけを比べる。無地の部分は証拠に数えない。
    func match(to next: FrameSignature, expected: Int?) -> Match {
        guard next.height == height else { return .lost }
        let bins = Self.bins, count = height * bins

        var diff = [Float](repeating: 0, count: count)
        vDSP_vsub(values, 1, next.values, 1, &diff, 1, vDSP_Length(count))
        vDSP_vabs(diff, 1, &diff, 1, vDSP_Length(count))

        func rowMoved(_ y: Int) -> Bool {
            var peak: Float = 0
            diff.withUnsafeBufferPointer { vDSP_maxv($0.baseAddress! + y * bins, 1, &peak, vDSP_Length(bins)) }
            return peak > Self.still
        }
        // 上下の端の、動いていない帯（固定ヘッダー・フッター）
        var top = 0
        while top < height, !rowMoved(top) { top += 1 }
        if top == height { return .unchanged }
        var bottom = 0
        while !rowMoved(height - 1 - bottom) { bottom += 1 }
        let staticBottom = bottom

        // 無地が続くと帯が大きく見えるので、比べる範囲は残しておく
        let y0 = min(top, height * 2 / 5), y1 = height - min(bottom, height * 2 / 5)
        let rows = y1 - y0

        // 動いていない列（固定のサイドバーなど）は比べない
        var active = [Bool](repeating: false, count: bins)
        for b in 0..<bins {
            var peak: Float = 0
            diff.withUnsafeBufferPointer { vDSP_maxv($0.baseAddress! + b, vDSP_Stride(bins), &peak, vDSP_Length(height)) }
            active[b] = peak > Self.still
        }

        let fineA = edges(y0: y0, rows: rows, active: active, bins: bins)
        let fineB = next.edges(y0: y0, rows: rows, active: active, bins: bins)
        let coarseA = edges(y0: y0, rows: rows, active: active, bins: Self.coarseBins)
        let coarseB = next.edges(y0: y0, rows: rows, active: active, bins: Self.coarseBins)

        let limit = rows - max(16, rows / 12)
        guard limit > 0 else { return .lost }
        var scores: [(shift: Int, score: Float)] = []
        for s in -limit...limit {
            if let score = Self.score(coarseA, coarseB, shift: s) { scores.append((s, score)) }
        }

        // 粗い比較の上位だけを細かく比べ直す
        let refined = scores.sorted { $0.score < $1.score }.prefix(40).map(\.shift)
        let fine = refined.filter { $0 != 0 }
            .compactMap { s in Self.score(fineA, fineB, shift: s).map { (shift: s, score: $0) } }
        let best = fine.min { $0.score < $1.score }

        // 点滅するカーソルや時計など、一部だけが変わった（動いていない列も含めて、全体で比べる）
        let all = [Bool](repeating: true, count: bins)
        let still = Self.score(edges(y0: 0, rows: height, active: all, bins: bins),
                               next.edges(y0: 0, rows: height, active: all, bins: bins), shift: 0)
        if let still, still <= 0.05, still <= (best?.score ?? 1) + 0.02 || best!.score > Self.acceptable { return .unchanged }
        guard let best, best.score <= Self.acceptable else { return .lost }

        let rivals = fine.filter { $0.score <= min(best.score + 0.04, Self.acceptable) }
        let ambiguous = rivals.contains { abs($0.shift - best.shift) > 2 }
        var chosen = best.shift
        if ambiguous, let expected {
            let near = rivals.min { abs($0.shift - expected) < abs($1.shift - expected) }!
            // 近い候補のまわりで最もよく合う位置にする
            chosen = rivals.filter { abs($0.shift - near.shift) <= 2 }.min { $0.score < $1.score }!.shift
        }
        return .moved(shift: chosen, ambiguous: ambiguous, staticBottom: staticBottom)
    }

    private struct Edges {
        var bins: Int
        var rows: Int
        var values: [Float]
        /// 先頭からその行の手前までの、縁の強さの合計
        var strength: [Float]
    }

    /// 1 つ上の行との明るさの差
    private func edges(y0: Int, rows: Int, active: [Bool], bins: Int) -> Edges {
        let group = Self.bins / bins
        var result = [Float](repeating: 0, count: rows * bins)
        var strength = [Float](repeating: 0, count: rows + 1)
        for r in 0..<rows {
            var sum: Float = 0
            if r > 0 { // 範囲の最初の行は、帯との境目なので使わない
                let y = y0 + r
                for b in 0..<Self.bins where active[b] {
                    result[r * bins + b / group] += values[y * Self.bins + b] - values[(y - 1) * Self.bins + b]
                }
                for b in 0..<bins { sum += abs(result[r * bins + b]) }
            }
            strength[r + 1] = strength[r] + sum
        }
        return Edges(bins: bins, rows: rows, values: result, strength: strength)
    }

    /// a の shift 行目からと b の先頭からを重ねたときの差（0〜1）。比べる材料が足りなければ nil
    private static func score(_ a: Edges, _ b: Edges, shift: Int) -> Float? {
        let offsetA = max(0, shift), offsetB = max(0, -shift)
        let overlap = a.rows - abs(shift)
        guard overlap > 0 else { return nil }
        let strengthA = a.strength[offsetA + overlap] - a.strength[offsetA]
        let strengthB = b.strength[offsetB + overlap] - b.strength[offsetB]
        let whole = min(a.strength[a.rows], b.strength[b.rows])
        let total = strengthA + strengthB
        // 罫線 1 本だけの一致などを信用しない
        guard total > 60, min(strengthA, strengthB) >= whole * 0.08 else { return nil }
        let n = overlap * a.bins
        var sum: Float = 0
        a.values.withUnsafeBufferPointer { pa in
            b.values.withUnsafeBufferPointer { pb in
                let blockA = pa.baseAddress! + offsetA * a.bins, blockB = pb.baseAddress! + offsetB * a.bins
                withUnsafeTemporaryAllocation(of: Float.self, capacity: n) { tmp in
                    vDSP_vsub(blockA, 1, blockB, 1, tmp.baseAddress!, 1, vDSP_Length(n))
                    vDSP_svemg(tmp.baseAddress!, 1, &sum, vDSP_Length(n))
                }
            }
        }
        return sum / total
    }
}
