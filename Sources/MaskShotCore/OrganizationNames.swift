import Foundation

/// 「株式会社」などの法人格を手がかりに社名を見つける。法人格のない社名は LLM が受け持つ。
public enum OrganizationNames {
    private static let legalForm = "株式会社|有限会社|合同会社|合資会社|合名会社|(?:一般|公益)?(?:社団|財団)法人|学校法人|医療法人|宗教法人|社会福祉法人|独立行政法人|国立大学法人|特定非営利活動法人|NPO法人|[㈱㈲]|[（(][株有同][）)]"
    private static let englishForm = "Co\\.?,?\\s?Ltd\\.?|Pte\\.?\\s?Ltd\\.?|Inc\\.?|LLC|Ltd\\.?|Corp\\.?|Corporation|Limited|K\\.K\\.|GmbH"
    /// 漢字・カタカナ・英数字。ひらがなは助詞と区別できないので、名前の先頭にあるときだけ認める
    private static let nameChar = "[一-龥々ァ-ヴーA-Za-z0-9Ａ-Ｚａ-ｚ０-９&＆・.\\-]"

    private static func re(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }

    private static let patterns = [
        // 株式会社〇〇
        re("(?:\(legalForm))\\s?(?:\(nameChar){1,24}|[ぁ-ん]{2,8}\(nameChar){0,16})"),
        // 〇〇株式会社
        re("\(nameChar){1,24}(?:\(legalForm))"),
        // みどり物産株式会社：ひらがなで始まる名前は、行や語の先頭にあるときだけ
        re("(?<![一-龥々ぁ-んァ-ヴーA-Za-z0-9])[ぁ-ん]{2,8}\(nameChar){0,20}(?:\(legalForm))"),
        // 銀行口座の名義：カ）サンプル、ド）サンプル、サンプル（カ
        re("(?<![ァ-ヴー])(?:カ|ド|ユ|シャ|シヤ|ザイ|ガク|イ)[）)][ァ-ヴー]{2,24}"),
        re("[ァ-ヴー]{2,24}[（(](?:カ|ド|ユ)(?![ァ-ヴー])[）)]?"),
        // 〇〇 株式会社（後ろに名前が続くなら、そちらの社名とみなす）
        re("\(nameChar){2,24}\\s(?:\(legalForm))(?!\\s?[一-龥々ァ-ヴーA-Za-zぁ-ん])"),
        // Sample Trading Co., Ltd.
        re("(?:[A-Z][A-Za-z0-9&'.\\-]*\\s){0,3}[A-Z][A-Za-z0-9&'\\-]*,?\\s(?:\(englishForm))(?![A-Za-z])"),
    ]
    private static let honorific = re("(?:御中|様|殿)$")
    private static let anyForm = re("^\\s*(?:\(legalForm))\\s*|\\s*(?:\(legalForm))\\s*$|,?\\s(?:\(englishForm))$")

    private static func removing(_ regex: NSRegularExpression, from s: String) -> String {
        regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
    }

    static func detect(in line: OCRLine) -> [Finding] {
        let chars = Array(line.text)
        return patterns.flatMap { $0.matches(in: line.text, range: NSRange(line.text.startIndex..., in: line.text)) }.compactMap {
            guard let r = line.text.characterRange(from: $0.range) else { return nil }
            let text = removing(honorific, from: String(chars[r]))
            let core = core(of: text)
            guard (core != text || text.contains { "（）()".contains($0) }), core.contains(where: \.isLetter) else { return nil }
            return Finding(lineID: line.id, range: r.lowerBound..<(r.lowerBound + text.count), text: text, category: .organization)
        }
    }

    /// 法人格を除いた名前
    static func core(of name: String) -> String {
        removing(anyForm, from: name).trimmingCharacters(in: .whitespaces)
    }

    // 件名の「【ABC再構築】」「RE: 【ABC Payroll…」。閉じ括弧は、表示が切れて見えないことがある
    private static let acronym = re("[【\\[［〔]\\s?([A-Z][A-Z0-9&]{1,7})(?![A-Za-z0-9])")
    private static let commonAcronyms: Set<String> = [
        "AI", "API", "APP", "AWS", "BCC", "BUG", "CC", "CI", "CSS", "CSV", "DB", "DEBUG", "DM", "DNS", "ERROR", "FAQ", "FAX", "FIX",
        "FW", "FWD", "FYI", "GCP", "HR", "HTML", "HTTP", "ID", "IMPORTANT", "INFO", "IP", "IT", "JSON", "JST", "MTG", "NEW", "NG",
        "OK", "OS", "PC", "PDF", "PM", "PMO", "PR", "QA", "RE", "SNS", "SQL", "SSO", "TBD", "TEL", "TEST", "TODO", "UI", "URGENT",
        "URL", "UTC", "UX", "VPN", "WARN", "WARNING", "WEB", "WIP", "ZIP", "ZOOM",
    ]
    // 「【ネオテック・検討依頼】」のように、括弧の先頭にあるカタカナの名前
    private static let katakanaName = re("【\\s?([ァ-ヴー]{3,16})(?![ァ-ヴー])")
    private static let commonKatakana = [
        "アップデート", "アンケート", "イベント", "インシデント", "ウェビナー", "エラー", "オンライン", "カレンダー", "キャンセル", "キャンペーン",
        "クーポン", "サーバ", "サービス", "サポート", "サンプル", "システム", "シフト", "スケジュール", "セキュリティ", "セミナー", "セール", "タスク",
        "ダウンロード", "テスト", "データ", "デモ", "ニュース", "ノート", "バグ", "パスワード", "フォロー", "プレゼント", "プレスリリース", "プロジェクト",
        "ポイント", "ポータル", "マニュアル", "ミーティング", "メール", "メモ", "メンテナンス", "ライブ", "リマインド", "リマインダ", "リリース", "レビュー", "レポート", "ログイン",
    ]

    /// 件名の括弧の先頭にある英大文字の略称やカタカナの名前（取引先や案件の名前のことが多い）と、同じ名前のほかの出現箇所。
    /// LLM は同じ画面でも拾ったり拾わなかったりするので、規則で拾う。名前とは限らないため low にする
    static func bracketedNames(in lines: [OCRLine]) -> [Finding] {
        var names: [String] = []
        for line in lines {
            let text = line.text
            for match in acronym.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(match.range(at: 1), in: text) else { continue }
                let name = String(text[r])
                if !commonAcronyms.contains(name), !names.contains(name) { names.append(name) }
            }
            for match in katakanaName.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(match.range(at: 1), in: text) else { continue }
                let name = String(text[r])
                if !commonKatakana.contains(where: { name.hasPrefix($0) || name.hasSuffix($0) }), !names.contains(name) { names.append(name) }
            }
        }
        return lines.flatMap { line -> [Finding] in
            let chars = Array(line.text)
            return names.flatMap { TextMatcher.occurrences(of: $0, in: line.text) }.map {
                Finding(lineID: line.id, range: $0, text: String(chars[$0]), category: .organization, confidence: .low)
            }
        }
    }

    /// 見つかった社名から法人格を除いた書き方（「株式会社サンプル商事」に対する「サンプル商事」）を、ほかの場所から探す
    public static func shortMentions(of findings: [Finding], in lines: [OCRLine]) -> [Finding] {
        var cores: [String] = []
        for f in findings where f.category == .organization {
            let c = core(of: f.text)
            // 短い名前は普通の語と区別できない
            let isASCII = c.allSatisfy(\.isASCII)
            if c != f.text, c.count >= (isASCII ? 4 : 3), !cores.contains(c) { cores.append(c) }
        }
        var result: [Finding] = []
        for line in lines {
            let chars = Array(line.text)
            for range in cores.flatMap({ TextMatcher.occurrences(of: $0, in: line.text) }) {
                let f = Finding(lineID: line.id, range: range, text: String(chars[range]), category: .organization)
                if !(findings + result).contains(where: { f.isContained(in: $0) }) { result.append(f) }
            }
        }
        return result
    }
}
