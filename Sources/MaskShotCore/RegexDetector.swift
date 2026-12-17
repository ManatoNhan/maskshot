import Foundation

/// 正規表現で書式の決まった機微情報を見つける。
public enum RegexDetector {
    public typealias Finding = MaskShotCore.Finding

    // 全角数字・各種ハイフンも対象にする
    private static let d = "[0-9０-９]"
    private static let hyphen = "[\\-‐‑–—―−－ー]"
    private static let phoneSep = "(?:\\s?\(hyphen)\\s?|\\s|[()（）]){1,2}"

    private struct Rule {
        let category: CandidateCategory
        let regex: NSRegularExpression
        /// 取り出した文字列の追加チェック
        var validate: ((String) -> Bool)? = nil
        /// 住所らしい行（またはその前後の行）でだけ使う
        var needsAddressContext = false
        /// 「郵便番号」などの見出しがある行（またはその前後の行）でだけ使う
        var needsPostalLabel = false
    }

    private static func re(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // パターンはコード内の固定文字列なので、失敗したらプログラムの誤り
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static let rules: [Rule] = [
        // メールアドレス（OCR は「.」を「,」と読み違えることがある）
        Rule(category: .email, regex: re("[A-Za-z0-9._%+,\\-]+@[A-Za-z0-9\\-]+(?:\\.[A-Za-z0-9\\-]+)*\\.[A-Za-z]{2,}")),

        // 「name@example…」のように、表示が途中で切れたメールアドレス
        Rule(category: .email, regex: re(
            "[A-Za-z0-9._%+,\\-]+@[A-Za-z0-9\\-]+(?:\\.[A-Za-z0-9\\-]+)*\\s?(?:\\.{2,}|…|・{2,})")),

        // ドメインの「.」が空白やカンマに読まれたメールアドレス（name@example com）
        Rule(category: .email, regex: re(
            "[A-Za-z0-9._%+,\\-]+@[A-Za-z0-9\\-]+(?:\\.[A-Za-z0-9\\-]+)*(?:, ?| )(?:com|net|org|io|dev|jp|(?:co|ne|or|ac|go)[., ] ?jp)(?![A-Za-z0-9])")),

        // 「名前 <name@example.com>」の「@」が読めなかったもの（macOS 27.3 の OCR は「c」と読むことがある）。
        // 山かっこの中で、よくあるドメインで終わるものだけ
        Rule(category: .email, regex: re(
            "(?<=<)[A-Za-z0-9._%+\\-]+\\.(?:com|net|org|io|dev|info|biz|jp)(?=>)")),

        // APIキー・トークン
        Rule(category: .apiKey, regex: re("sk-(?:proj-|ant-)?[A-Za-z0-9_\\-]{16,}")),
        Rule(category: .apiKey, regex: re("gh[pousr]_[A-Za-z0-9]{20,}")),
        Rule(category: .apiKey, regex: re("github_pat_[A-Za-z0-9_]{20,}")),
        Rule(category: .apiKey, regex: re("xox[abposr]-[A-Za-z0-9\\-]{10,}")),
        Rule(category: .apiKey, regex: re("(?:AKIA|ASIA)[0-9A-Z]{16}")),
        Rule(category: .apiKey, regex: re("eyJ[A-Za-z0-9_\\-]{10,}(?:\\.[A-Za-z0-9_\\-]+){0,2}")),
        Rule(category: .apiKey, regex: re("(?<![A-Za-z0-9])[A-Za-z0-9]{32,}(?![A-Za-z0-9])")),

        // URL・IPアドレス
        Rule(category: .urlOrIP, regex: re("(?:https?://|www\\.)[^\\s<>\"'（）()「」『』、。]+", .caseInsensitive)),
        Rule(category: .urlOrIP, regex: re(
            "(?<![0-9.])(?:(?:25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\\.){3}(?:25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])(?![0-9.])")),

        // カード番号：13〜16桁＋Luhn
        Rule(category: .creditCard, regex: re("(?<!\(d))(?:\(d)[\\s\\-]?){12,15}\(d)(?!\(d))"),
             validate: { s in
                 let digits = normalizedDigits(s)
                 return (13...16).contains(digits.count) && luhn(digits)
             }),

        // 電話番号：区切りあり（ハイフン・空白・括弧）
        Rule(category: .phone, regex: re(
            "(?<!\(d))(?:[+＋](?:81|８１)[\\s\\-－−]?(?:[(（][0０][)）]\\s?)?\(d){1,4}|[(（]?[0０]\(d){1,4})\(phoneSep)\(d){1,4}\(phoneSep)\(d){3,4}(?!\(d))"),
             validate: isPhoneNumber),
        // 電話番号：区切りなし
        Rule(category: .phone, regex: re("(?<!\(d))(?:[+＋](?:81|８１)|[0０])\(d){9,10}(?!\(d))"),
             validate: isPhoneNumber),

        // 郵便番号：〒つきは常に、〒なしは住所らしい行の近くだけ
        Rule(category: .postalCode, regex: re("〒\\s?\(d){3}\(hyphen)?\(d){4}(?!\(d))")),
        Rule(category: .postalCode, regex: re("(?<!\(d))\(d){3}\(hyphen)\(d){4}(?!\(d))"),
             needsAddressContext: true),
        // 区切りのない 7 桁は、「郵便番号」の見出しの近くだけ
        Rule(category: .postalCode, regex: re("(?<![0-9０-９\\-－])\(d){7}(?![0-9０-９\\-－])"), needsPostalLabel: true),

        // スキーム（https://）のない URL：よくあるドメインで終わるものだけ。メールアドレスの一部は除く
        Rule(category: .urlOrIP, regex: re(
            "(?<![A-Za-z0-9@._\\-/])(?:[A-Za-z0-9](?:[A-Za-z0-9\\-]{0,61}[A-Za-z0-9])?\\.)+"
            + "(?:com|net|org|io|dev|app|info|biz|jp)(?:/[^\\s<>\"'（）()「」、。]*)?(?![A-Za-z0-9.\\-@])", .caseInsensitive)),
    ]

    private static let postalLabel = re("郵便番号|〒|postal|zip", .caseInsensitive)

    private static let addressLike = re(
        "(北海道|東京都|京都府|大阪府|[一-龥]{1,3}県|[一-龥ぁ-んァ-ヶ]{1,6}[市区町村郡])")

    public static func isAddressLike(_ text: String) -> Bool {
        addressLike.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// 全角数字を半角にし、数字だけを残す
    public static func normalizedDigits(_ s: String) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            switch scalar.value {
            case 0x30...0x39: out.unicodeScalars.append(scalar)
            case 0xFF10...0xFF19: out.unicodeScalars.append(Unicode.Scalar(scalar.value - 0xFF10 + 0x30)!)
            default: break
            }
        }
        return out
    }

    public static func luhn(_ digits: String) -> Bool {
        var sum = 0
        for (i, ch) in digits.reversed().enumerated() {
            guard var n = ch.wholeNumberValue else { return false }
            if i % 2 == 1 {
                n *= 2
                if n > 9 { n -= 9 }
            }
            sum += n
        }
        return !digits.isEmpty && sum % 10 == 0
    }

    /// 国内の番号に直して 10 桁か 11 桁なら電話番号とみなす
    static func isPhoneNumber(_ s: String) -> Bool {
        var digits = normalizedDigits(s)
        let international = s.contains("+") || s.contains("＋")
        if international {
            guard digits.hasPrefix("81") else { return false }
            digits = String(digits.dropFirst(2))
            if !digits.hasPrefix("0") { digits = "0" + digits } // +81(0)45… の (0) はそのまま
        }
        guard digits.hasPrefix("0") else { return false }
        return digits.count == 10 || digits.count == 11
    }

    /// URL の末尾に付いた句読点などは外す
    private static func trimTrailing(_ text: String, _ range: Range<Int>, category: CandidateCategory) -> (String, Range<Int>) {
        guard category == .urlOrIP else { return (text, range) }
        var t = text
        var upper = range.upperBound
        while let last = t.last, ".,;:!?)）]」".contains(last) {
            t.removeLast()
            upper -= 1
        }
        return (t, range.lowerBound..<upper)
    }

    public static func detect(in lines: [OCRLine], enabled: Set<CandidateCategory> = Set(CandidateCategory.allCases)) -> [Finding] {
        var results: [Finding] = []
        var continued: [Finding] = [] // 折り返した次の行の分
        for (index, line) in lines.enumerated() {
            let text = line.text
            let nsRange = NSRange(text.startIndex..., in: text)
            var addressContext: Bool?
            var postalContext: Bool?
            var lineFindings: [Finding] = []

            for rule in rules where enabled.contains(rule.category) {
                if rule.needsAddressContext {
                    if addressContext == nil {
                        let neighbors = [index - 1, index, index + 1].filter { lines.indices.contains($0) }
                        addressContext = neighbors.contains { isAddressLike(lines[$0].text) }
                    }
                    guard addressContext == true else { continue }
                }
                if rule.needsPostalLabel {
                    if postalContext == nil {
                        let neighbors = [index - 1, index].filter { lines.indices.contains($0) }
                        postalContext = neighbors.contains {
                            postalLabel.firstMatch(in: lines[$0].text, range: NSRange(lines[$0].text.startIndex..., in: lines[$0].text)) != nil
                        }
                    }
                    guard postalContext == true else { continue }
                }
                for match in rule.regex.matches(in: text, range: nsRange) {
                    guard let r = Range(match.range, in: text), let charRange = text.characterRange(from: match.range) else { continue }
                    let (matched, trimmedRange) = trimTrailing(String(text[r]), charRange, category: rule.category)
                    guard !matched.isEmpty else { continue }
                    if let validate = rule.validate, !validate(matched) { continue }
                    let finding = Finding(lineID: line.id, range: trimmedRange, text: matched, category: rule.category)
                    let next = WrappedText.continuations(
                        of: finding, reachesLineEnd: charRange.upperBound == text.count, lines: lines)
                    if !next.isEmpty { // 行をまたいで続くなら、行末の記号も一部とみなす
                        lineFindings.append(Finding(lineID: line.id, range: charRange, text: String(text[r]), category: rule.category))
                        continued += next
                    } else {
                        lineFindings.append(finding)
                    }
                }
            }
            if enabled.contains(.organization) { lineFindings += OrganizationNames.detect(in: line) }
            results.append(contentsOf: Finding.removeContained(lineFindings))
        }
        if enabled.contains(.organization) { results += OrganizationNames.bracketedNames(in: lines) }
        let extra = SecretPatterns.detect(in: lines, enabled: enabled)
            + (enabled.contains(.email) ? WrappedText.emailHeads(of: results.filter { $0.category == .email }, lines: lines) : [])
        return Finding.removeContained(extra + results + continued + LabeledSecret.detect(in: lines, enabled: enabled))
    }
}
