import Foundation

/// 書き方で値の場所がわかる秘密の情報：
/// - `SLACK_BOT_TOKEN=…` のような環境変数の代入（値の途中に OCR が記号を挟んでも、行末までを値とみなす）
/// - `Authorization: Bearer …` のトークン（JWT の途中に OCR が空白を入れても、行末まで）
/// - `postgres://user:パスワード@host` の接続文字列のパスワード
/// - JSON などの `"email": "…"` の値（OCR が「@」を読めなかったときの補い）
enum SecretPatterns {
    private static func re(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static let envAssignment = re(
        "^\\s*(?:export\\s+)?([A-Za-z][A-Za-z0-9_]*(?:TOKEN|KEY|SECRET|PASSWORD|PASSWD|PASS|PWD)[A-Za-z0-9_]*)\\s*=\\s*(\\S.*?)\\s*$",
        .caseInsensitive)
    private static let bearer = re("(?<![A-Za-z])Bearer\\s+(\\S.*?)\\s*$", .caseInsensitive)
    private static let connection = re(
        "[A-Za-z][A-Za-z0-9+.\\-]*://[^\\s:/@]+:\\s?(\\S+)@[A-Za-z0-9.\\-]+(?::\\d+)?(?:/|\\s|$)")
    private static let emailValue = re(
        "[\"“”']?e-?mail[\"“”']?\\s*[:：]\\s*[\"“”']?([A-Za-z0-9._%+\\-]+\\.(?:com|net|org|io|dev|jp))(?![A-Za-z0-9])",
        .caseInsensitive)

    static func detect(in lines: [OCRLine], enabled: Set<CandidateCategory>) -> [Finding] {
        var result: [Finding] = []
        for line in lines {
            let text = line.text
            func add(_ regex: NSRegularExpression, _ category: CandidateCategory,
                     check: (String) -> Bool = { _ in true }, wraps: Bool = false) {
                guard enabled.contains(category) else { return }
                for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    let g = m.range(at: m.numberOfRanges - 1)
                    guard var range = text.characterRange(from: g) else { continue }
                    let chars = Array(text)
                    // 値を囲む引用符・行末の「\」は値に含めない
                    while range.count > 1, "\"'“”’\\".contains(chars[range.upperBound - 1]) { range = range.lowerBound..<(range.upperBound - 1) }
                    while range.count > 1, "\"'“”’".contains(chars[range.lowerBound]) { range = (range.lowerBound + 1)..<range.upperBound }
                    let value = String(chars[range])
                    guard value.count >= 6, check(value) else { continue }
                    let f = Finding(lineID: line.id, range: range, text: value, category: category)
                    result.append(f)
                    if wraps { result += WrappedText.continuations(of: f, reachesLineEnd: true, lines: lines) }
                }
            }
            if let m = envAssignment.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let r = Range(m.range(at: 1), in: text) {
                let isPassword = text[r].range(of: "PASS|PWD", options: [.regularExpression, .caseInsensitive]) != nil
                // 値が数字だけ・単語だけ（ポート番号や true など）のものは除く
                add(envAssignment, isPassword ? .password : .apiKey,
                    check: { v in v.contains { $0.isNumber } && v.contains { $0.isLetter } })
            }
            add(bearer, .apiKey, check: { v in v.contains { $0.isNumber } }, wraps: true)
            add(connection, .password)
            add(emailValue, .email, check: { !$0.contains("@") })
        }
        return result
    }
}
