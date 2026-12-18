import CoreGraphics
import Foundation

/// 「パスワード：」のような見出しを手がかりに、書式の決まっていない秘密の値を見つける。
///
/// 値は見出しと同じ行・右隣・すぐ下のどこかにある。取りこぼすほうが危ないので、
/// 迷うものは捨てずに low で候補にする。
enum LabeledSecret {
    private struct Label {
        let category: CandidateCategory
        let regex: NSRegularExpression
        /// ほかの意味でもよく使う語（pass、token など）。短い値は拾わない
        var isWeak = false
        /// 英語の見出しは、空白だけで区切られた普通の単語（Password reset など）を値とみなさない
        var isEnglish = false
    }

    // OCR は長音を横棒や「一」と読み違える
    private static let bar = "[ー一\\-‐–—―−]"
    /// 見出しの直後に付く補足：「（初期）」「(temporary)」「確認用」や、JSON の閉じ引用符
    private static let suffix = "(?:\\s?[（(][^）)]{1,16}[）)]|確認用?|[（(]?再入力[）)]?|欄)?[\"'”’]?"

    private static func label(_ category: CandidateCategory, _ words: String, weak: Bool = false, english: Bool = false) -> Label {
        Label(category: category,
              regex: try! NSRegularExpression(pattern: "(?:\(words))\(suffix)", options: .caseInsensitive),
              isWeak: weak, isEnglish: english)
    }

    private static let labels: [Label] = [
        label(.password, "[パハ]スワ\(bar)ド|ﾊﾟｽﾜｰﾄﾞ|パスコ\(bar)ド|パスフレ\(bar)ズ|暗証番号|暗証コ\(bar)ド|認証コ\(bar)ド|確認コ\(bar)ド|セキュリティコ\(bar)ド|PINコ\(bar)ド"),
        label(.password, "pass\\s?word|passwd|passcode|passphrase|(?<![A-Za-z])(?:pwd|pw)(?![A-Za-z])", english: true),
        label(.password, "(?<![A-Za-z])(?:pass|pin)(?![A-Za-z])", weak: true, english: true),
        label(.apiKey, "API\\s?キ\(bar)|アクセスキ\(bar)|シ\(bar)クレット(?:キ\(bar))?|秘密鍵|(?:アクセス)?ト\(bar)クン"),
        label(.apiKey, "api[ _\\-]?key|access[ _\\-]?key|secret(?:[ _\\-]?(?:access[ _\\-]?)?key)?(?![A-Za-z])", english: true),
        label(.apiKey, "(?<![A-Za-z])token(?![A-Za-z])", weak: true, english: true),
    ]

    /// 値ではなさそうな語
    private static let commonWords: Set<String> = [
        "required", "optional", "string", "null", "nil", "none", "true", "false", "undefined", "invalid", "incorrect", "expired",
        "login", "signin", "signup", "submit", "cancel", "next", "back", "show", "hide", "forgot", "reset", "change", "save",
        "edit", "copy", "email", "username", "name", "user", "enter", "must", "cannot", "here", "google", "password", "token",
    ]

    private enum Separator { case explicit, particle, space }

    static func detect(in lines: [OCRLine], enabled: Set<CandidateCategory>) -> [Finding] {
        var result: [Finding] = []
        for line in lines {
            let chars = Array(line.text)
            for label in labels where enabled.contains(label.category) {
                let matches = label.regex.matches(in: line.text, range: NSRange(line.text.startIndex..., in: line.text))
                for match in matches {
                    guard let r = line.text.characterRange(from: match.range) else { continue }
                    // シェルのコマンド（「% pwd」「$ pass show」）は見出しではない
                    if label.isEnglish, String(chars[..<r.lowerBound]).range(of: "(?:^|\\s)[%$❯➜]\\s+$", options: .regularExpression) != nil {
                        continue
                    }
                    let (separator, start) = separator(after: r.upperBound, in: chars)
                    if start < chars.count {
                        if let separator, let (range, confidence) = inlineValue(chars, from: start, separator: separator, label: label) {
                            result.append(finding(line, chars, range, label, confidence))
                        }
                    } else if separator == .explicit || r.lowerBound <= 12 {
                        // 見出しだけの行：値は右隣かすぐ下
                        result += separateValues(of: line, explicit: separator == .explicit, label: label, lines: lines)
                    }
                }
            }
        }
        return result
    }

    private static func finding(_ line: OCRLine, _ chars: [Character], _ range: Range<Int>, _ label: Label,
                                _ confidence: CandidateConfidence) -> Finding {
        Finding(lineID: line.id, range: range, text: String(chars[range]), category: label.category, confidence: confidence)
    }

    /// 見出しの後ろの区切りと、値の始まる位置
    private static func separator(after index: Int, in chars: [Character]) -> (Separator?, Int) {
        var i = index
        func skipSpaces() { while i < chars.count, chars[i].isWhitespace { i += 1 } }
        skipSpaces()
        var kind: Separator? = i > index ? .space : nil
        if i < chars.count {
            if ":：=＝;；→".contains(chars[i]) {
                kind = .explicit
                while i < chars.count, ":：=＝;；→>".contains(chars[i]) { i += 1 }
            } else if chars[i] == "は" {
                kind = .particle
                i += 1
                if i < chars.count, "、,".contains(chars[i]) { i += 1 }
            } else if i > index, i + 2 < chars.count, String(chars[i...(i + 1)]).lowercased() == "is", chars[i + 2].isWhitespace {
                kind = .particle
                i += 2
            }
        }
        skipSpaces()
        while i < chars.count, "\"'“”‘’「『`".contains(chars[i]) { i += 1 }
        skipSpaces()
        return (kind, i)
    }

    /// 半角・全角の英数字と記号
    private static func isValueCharacter(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x21...0x7E).contains(v) || (0xFF01...0xFF5E).contains(v) && !"（），：；".contains(c) || c == "￥" || c == "¥"
    }
    private static func isAlphanumeric(_ c: Character) -> Bool { isValueCharacter(c) && (c.isLetter || c.isNumber) }

    /// start から続く値の範囲。OCR が途中に空白を入れることがあるので、空白をはさんだ英数字も含める
    private static func run(_ chars: [Character], from start: Int) -> Range<Int>? {
        var end = start, i = start
        while i < chars.count {
            var j = i
            while j < chars.count, isValueCharacter(chars[j]) { j += 1 }
            guard j > i else { break }
            // 「ID:」のような次の見出しは含めない
            if i > start, chars[j - 1] == ":" || (j < chars.count && chars[j] == "：") { break }
            end = j
            while j < chars.count, chars[j].isWhitespace { j += 1 }
            if j == end { break }
            i = j
        }
        while end > start, "\"'`,;".contains(chars[end - 1]) { end -= 1 }
        // ●●●● や **** のように、すでに伏せてあるものは対象にしない
        guard end > start, chars[start..<end].contains(where: isAlphanumeric) else { return nil }
        return start..<end
    }

    private static func looksRandom(_ s: ArraySlice<Character>) -> Bool {
        s.contains { $0.isNumber } || s.dropLast().contains { isValueCharacter($0) && !$0.isLetter && !"-.'".contains($0) }
    }

    private static func inlineValue(_ chars: [Character], from start: Int, separator: Separator,
                                    label: Label) -> (Range<Int>, CandidateConfidence)? {
        guard var range = run(chars, from: start) else { return nil }
        if separator != .explicit { // 文の中なら最初の 1 語だけ
            let end = chars[range].firstIndex { $0.isWhitespace } ?? range.upperBound
            range = range.lowerBound..<end
        }
        let value = chars[range]
        let common = commonWords.contains(String(value).lowercased())
        if separator == .explicit {
            if label.isWeak, value.count < 4 { return nil }
            // キーやトークンに空白は入らない。文字だけの語が空白で並ぶものは、名前や説明（「秘密鍵：MaskShot Local Signing の鍵」）
            if label.category == .apiKey, value.contains(where: \.isWhitespace),
               value.split(whereSeparator: \.isWhitespace).allSatisfy({ $0.allSatisfy(\.isLetter) }) { return nil }
            return (range, common || value.count < 4 ? .low : .high)
        }
        guard value.count >= 4, !common else { return nil }
        let random = looksRandom(value)
        if label.isEnglish, !random { return nil }
        return (range, random ? .high : .low)
    }

    private static func separateValues(of label: OCRLine, explicit: Bool, label kind: Label, lines: [OCRLine]) -> [Finding] {
        let h = max(label.box.height, 1)
        let others = lines.filter { $0.id != label.id && (0.5...2).contains($0.box.height / h) }
        let sameRow = others.filter { abs($0.box.midY - label.box.midY) < h * 0.6 }

        func value(_ line: OCRLine) -> Finding? {
            let chars = Array(line.text)
            let start = chars.firstIndex { !$0.isWhitespace && !"\"'“”‘’「『`:：".contains($0) } ?? chars.count
            guard let range = run(chars, from: start) else { return nil }
            let text = chars[range]
            let whole = !chars[range.upperBound...].contains { !$0.isWhitespace && !"\"'“”‘’」』`,;".contains($0) }
            let single = !text.contains { $0.isWhitespace }
            let common = commonWords.contains(String(text).lowercased())
            // 次の見出し（「ID:」など）は値ではない
            if text.last == ":" || (range.upperBound < chars.count && "：".contains(chars[range.upperBound])) { return nil }
            if explicit {
                if text.count < 4, !whole || kind.isWeak { return nil }
                return finding(line, chars, range, kind, whole && single && !common && text.count >= 4 ? .high : .low)
            }
            guard whole, single, !common, text.count >= 4 else { return nil }
            return finding(line, chars, range, kind, looksRandom(text) ? .high : .low)
        }

        if let right = sameRow.filter({ $0.box.minX >= label.box.maxX - h * 0.5 }).min(by: { $0.box.minX < $1.box.minX }),
           right.box.minX - label.box.maxX < h * 20, let f = value(right) { return [f] }

        // すぐ下（空行 1 つまで）。字下げされていてもよい
        let below = others.filter {
            $0.box.midY > label.box.maxY && $0.box.minX < label.box.maxX + h && $0.box.maxX > label.box.minX
        }.sorted { $0.box.minY < $1.box.minY }
        guard let first = below.first, first.box.minY - label.box.maxY < h * 2.6, let f = value(first) else { return [] }
        var result = [f]
        // 表の見出しなら、同じ列の下の行も値とみなす
        if !explicit, !sameRow.isEmpty {
            var previous = first
            for line in below.dropFirst() where abs(line.box.minX - first.box.minX) < h {
                guard line.box.minY - previous.box.maxY < h * 2.6, let next = value(line) else { break }
                result.append(next)
                previous = line
            }
        }
        return result
    }
}
