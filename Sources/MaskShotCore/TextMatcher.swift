import Foundation

/// 表記のゆれ（全角／半角、大文字／小文字、空白の有無）を吸収して文字列を探す。
public enum TextMatcher {
    struct Folded {
        var chars: [Character] = []
        /// chars の各文字が、元の文字列の何文字目か
        var map: [Int] = []
    }

    static let dashes: Set<Character> = ["一", "ー", "-", "‐", "‑", "–", "—", "―", "−", "─"]

    static func fold(_ text: String) -> Folded {
        var result = Folded()
        for (i, ch) in text.enumerated() where !ch.isWhitespace {
            for c in String(ch).precomposedStringWithCompatibilityMapping.lowercased() where !c.isWhitespace {
                // OCR は「健一」の「一」を横棒と読み違えやすいので、同じ文字として扱う
                result.chars.append(dashes.contains(c) ? "ー" : c)
                result.map.append(i)
            }
        }
        return result
    }

    public static func normalized(_ text: String) -> String { String(fold(text).chars) }

    private static func isASCIIWord(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
    private static func isIdeograph(_ c: Character) -> Bool {
        c.unicodeScalars.first.map { (0x4E00...0x9FFF).contains($0.value) || $0.value == 0x3005 } ?? false
    }
    /// 漢字の名前の直後に残った横棒（読み違えた「一」の可能性が高い）まで範囲を広げる。例：「佐藤 健-」
    static func extendOverTrailingDash(_ range: Range<Int>, in chars: [Character]) -> Range<Int> {
        guard let last = chars[range].last, isIdeograph(last) else { return range }
        var i = range.upperBound
        while i < chars.count, chars[i].isWhitespace { i += 1 }
        guard i < chars.count, i - range.upperBound <= 1, dashes.contains(chars[i]) else { return range }
        // 「佐藤-営業部」のような区切りの横棒は含めない
        guard i + 1 >= chars.count || chars[i + 1].isWhitespace else { return range }
        return range.lowerBound..<(i + 1)
    }

    private static let honorifics: Set<Character> = ["様", "氏", "殿", "君"]

    /// term が現れる位置（元の文字列での Character の範囲）。
    /// - 英数字で始まる・終わる語は、単語の途中には一致させない（「Abe」が「Label」に一致しない）
    /// - 漢字 1 文字の語は、ほかの漢字に挟まれた位置には一致させない（「林」が「森林」に一致しない）
    public static func occurrences(of term: String, in text: String) -> [Range<Int>] {
        let needle = fold(term).chars
        guard let first = needle.first, let last = needle.last else { return [] }
        let original = Array(text)
        let hay = fold(text)
        guard hay.chars.count >= needle.count else { return [] }

        func foldedNeighbor(_ i: Int) -> Character? {
            original.indices.contains(i) ? fold(String(original[i])).chars.first : nil
        }
        var found: [Range<Int>] = []
        var i = 0
        while i + needle.count <= hay.chars.count {
            guard hay.chars[i] == first, Array(hay.chars[i..<(i + needle.count)]) == needle else { i += 1; continue }
            let range = hay.map[i]..<(hay.map[i + needle.count - 1] + 1)
            let before = foldedNeighbor(range.lowerBound - 1), after = foldedNeighbor(range.upperBound)
            var ok = true
            if isASCIIWord(first), let before, isASCIIWord(before) { ok = false }
            if isASCIIWord(last), let after, isASCIIWord(after) { ok = false }
            if needle.count == 1, isIdeograph(first) {
                if let before, isIdeograph(before) { ok = false }
                if let after, isIdeograph(after), !honorifics.contains(after) { ok = false }
            }
            if ok { found.append(range); i += needle.count } else { i += 1 }
        }
        return found
    }
}
