import CoreGraphics
import Foundation

/// 折り返しで次の行に続いている URL や API キーの、続きの部分を見つける。
///
/// OCR は行ごとに文字を返すので、改行なのか折り返しなのかは文字だけではわからない。
/// 「行末まで続いている」「その行が段の右端まで埋まっている」「すぐ下の行の頭が URL の一部らしい」で判断する。
enum WrappedText {
    private static let connectors: Set<Character> = ["/", "-", "_", "=", "&", "?", "%", "#", "+", "~", ":"]
    private static let maxContinuations = 10

    static func continuations(of finding: Finding, reachesLineEnd: Bool, lines: [OCRLine]) -> [Finding] {
        let isURL = finding.category == .urlOrIP
            && ["http", "www."].contains { finding.text.lowercased().hasPrefix($0) }
        guard reachesLineEnd, isURL || finding.category == .apiKey,
              var current = lines.first(where: { $0.id == finding.lineID }) else { return [] }
        var result: [Finding] = []
        while result.count < maxContinuations, let next = lineBelow(current, in: lines),
              let last = current.text.last,
              let (range, confidence) = fragment(in: next, after: last, isURL: isURL),
              isFilled(current, next: next, in: lines, endsWithConnector: connectors.contains(last)) {
            let chars = Array(next.text)
            result.append(Finding(lineID: next.id, range: range, text: String(chars[range]),
                                  category: finding.category, source: finding.source, confidence: confidence))
            guard range.upperBound == chars.count else { break }
            current = next
        }
        return result
    }

    /// 行頭から始まるメールアドレスの、前の行の行末に残った前半（「invoice-receive.ac」＋「counting@…」）
    static func emailHeads(of findings: [Finding], lines: [OCRLine]) -> [Finding] {
        var result: [Finding] = []
        for f in findings where f.range.lowerBound == 0 {
            guard let line = lines.first(where: { $0.id == f.lineID }),
                  let above = lines.first(where: { $0.id != line.id && lineBelow($0, in: lines)?.id == line.id }) else { continue }
            let chars = Array(above.text)
            var lower = chars.count
            while lower > 0, let v = chars[lower - 1].asciiValue,
                  chars[lower - 1].isLetter || chars[lower - 1].isNumber || "._%+-".contains(chars[lower - 1]), v < 0x7F { lower -= 1 }
            guard chars.count - lower >= 2, chars[lower...].contains(where: \.isLetter),
                  isFilled(above, next: line, in: lines, endsWithConnector: true) else { continue }
            result.append(Finding(lineID: above.id, range: lower..<chars.count, text: String(chars[lower...]),
                                  category: .email, source: f.source, confidence: f.confidence))
        }
        return result
    }

    /// すぐ下にある、左端がそろった行（URL の前に文字があれば、折り返した行の左端は URL より左になる）
    private static func lineBelow(_ line: OCRLine, in lines: [OCRLine]) -> OCRLine? {
        let h = line.box.height
        return lines.filter { other in
            let gap = other.box.minY - line.box.maxY
            return other.id != line.id
                && other.box.midY > line.box.maxY - h * 0.2 && gap < h * 1.1
                && (0.6...1.7).contains(other.box.height / max(h, 1))
                && other.box.minX < line.box.minX + h * 1.5 && other.box.maxX > line.box.minX
        }.min { $0.box.minY < $1.box.minY }
    }

    /// 行の右端が、同じ段の行のいちばん右まで届いているか（途中で終わっていれば、ただの改行とみなす）
    private static func isFilled(_ line: OCRLine, next: OCRLine, in lines: [OCRLine], endsWithConnector: Bool) -> Bool {
        let h = line.box.height
        let right = lines.filter {
            abs($0.box.minX - next.box.minX) < h * 1.5 && abs($0.box.midY - line.box.midY) < h * 8
        }.map(\.box.maxX).max() ?? next.box.maxX
        // ブラウザは / や - の後ろで折り返すことがあり、その場合は右に空きが残る
        let slack = endsWithConnector ? max(h * 1.5, line.box.width * 0.35) : h * 1.5
        return line.box.maxX >= max(right, next.box.maxX) - slack
    }

    private static func fragment(in line: OCRLine, after last: Character, isURL: Bool) -> (Range<Int>, CandidateConfidence)? {
        let chars = Array(line.text)
        let allowed: (Character) -> Bool = { c in
            guard c.isASCII, let v = c.asciiValue, v > 0x20, v < 0x7F else { return false }
            return isURL ? !"<>\"'`".contains(c) : (c.isLetter || c.isNumber || "_-+/=.".contains(c))
        }
        var upper = chars.firstIndex { !allowed($0) } ?? chars.count
        let reachesEnd = upper == chars.count
        if !reachesEnd { // 文の途中で終わるなら、末尾の句読点は URL に含めない
            while upper > 0, ".,;:!?)]".contains(chars[upper - 1]) { upper -= 1 }
        }
        let token = String(chars[0..<upper])
        guard token.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }

        func matches(_ pattern: String) -> Bool { token.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        // 別の URL・メールアドレス・日付・時刻・箇条書きの番号は、続きではない
        if matches("^(https?:|www\\.)") || matches("^[^/@]+@[^/@]+\\.[a-z]{2,}$") || matches("^\\d{1,2}[.)]$")
            || matches("^(\\d{4}[-/.]\\d{1,2}([-/.]\\d{1,2})?|\\d{1,2}:\\d{2}(:\\d{2})?)$") { return nil }

        let strong = token.contains { $0.isNumber || "/?=&%_#-".contains($0) }
        if strong { return (0..<upper, .high) }
        // 英字だけの語は普通の単語かもしれない。行全体がその語だけか、記号の直後のときだけ、low で候補にする
        let midToken = connectors.contains(last) && last != "/" && last != ":"
        return reachesEnd || midToken ? (0..<upper, .low) : nil
    }
}
