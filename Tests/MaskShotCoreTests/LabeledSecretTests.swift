import CoreGraphics
import Testing
@testable import MaskShotCore

/// 1 文字 10px・行の高さ 18px・行の間隔 24px
private func cell(_ id: Int, _ text: String, x: CGFloat = 0, row: Int) -> OCRLine {
    OCRLine(id: id, text: text, box: CGRect(x: x, y: CGFloat(row) * 24, width: CGFloat(text.count) * 10, height: 18), charBoxes: [])
}

private func show(_ lines: [OCRLine], _ categories: Set<CandidateCategory>) -> [String] {
    RegexDetector.detect(in: lines).filter { categories.contains($0.category) }
        .map { "\($0.lineID):\($0.text)\($0.confidence == .low ? "?" : "")" }
}

@Suite struct LabeledSecretTests {
    func secrets(_ texts: [String]) -> [String] {
        show(texts.enumerated().map { cell($0, $1, row: $0) }, [.password, .apiKey])
    }

    @Test(arguments: [
        ("パスワード: hogehoge", "0:hogehoge"),
        ("パスワード：ｈｏｇｅ１２３４", "0:ｈｏｇｅ１２３４"),
        ("初期パスワード（仮）：Ab#9x!", "0:Ab#9x!"),
        ("パスワ-ド: hogehoge", "0:hogehoge"), // OCR の長音の読み違え
        ("パスワードは hogehogeです。", "0:hogehoge?"),
        ("パスワード hoge1234", "0:hoge1234"),
        ("暗証番号：1234", "0:1234"),
        ("認証コード: 482 913", "0:482 913"),
        ("Password: correct horse battery", "0:correct horse battery"),
        ("password is hunter22", "0:hunter22"),
        ("DB_PASSWORD=s3cret", "0:s3cret"),
        ("\"password\": \"hunter22\",", "0:hunter22"),
        ("PW：hogehoge ID: foo", "0:hogehoge"),
        ("ID/PASS: foo / hogehoge", "0:foo / hogehoge"),
        ("client_secret: abcdefg", "0:abcdefg"),
    ])
    func sameLine(text: String, expected: String) {
        #expect(secrets([text]) == [expected])
    }

    @Test func shellCommandIsNotALabel() {
        #expect(secrets(["% pwd", "/Users/dev/projects/crm-sync"]).isEmpty)
        #expect(secrets(["dev@mac app $ pwd", "/Users/dev/app"]).isEmpty)
        #expect(secrets(["PWD:", "hogehoge"]) == ["1:hogehoge"])
        // 空白で区切った普通の語は、キーの値ではない
        #expect(secrets(["自己署名証明書の秘密鍵：「MaskShot Local Signing」の鍵"]).isEmpty)
        #expect(secrets(["APIキー: sk-abc123def456"]) == ["0:sk-abc123def456"])
    }

    @Test(arguments: [
        "パスワードを入力してください", "パスワードは8文字以上で設定してください", "パスワードを忘れた方はこちら", "パスワード：別途お送りします",
        "パスワード: ●●●●●●", "Password: ********", "Password reset", "Forgot password?", "Token expired", "bypass: enabled", "pass: 12",
        "compass: north",
    ])
    func notSecret(text: String) {
        #expect(secrets([text]) == [])
    }

    @Test func nextLine() {
        #expect(secrets(["パスワード:", "hogehoge"]) == ["1:hogehoge"])
        #expect(secrets(["ログインパスワード", "hoge1234"]) == ["1:hoge1234"])
        #expect(secrets(["パスワード", "hogehoge"]) == ["1:hogehoge?"])
        #expect(secrets(["ID:", "foo", "パスワード:", "hogehoge", "よろしくお願いします"]) == ["3:hogehoge"])
        #expect(secrets(["パスワード:", "", "hogehoge"]) == ["2:hogehoge"]) // 空行をはさむ
        #expect(secrets(["パスワード:", "hogehoge（初回のみ）"]) == ["1:hogehoge?"])
        #expect(secrets(["パスワード:", "別途お送りします"]) == [])
        #expect(secrets(["Password", "Sign in"]) == [])
        #expect(secrets(["Password", "Login"]) == [])
    }

    @Test func rightCellAndColumn() {
        #expect(show([cell(0, "パスワード", row: 0), cell(1, "hoge1234", x: 200, row: 0), cell(2, "備考", row: 1)], [.password])
            == ["1:hoge1234"])
        // 表：見出しの下の列すべて
        #expect(show([
            cell(0, "ユーザー", row: 0), cell(1, "パスワード", x: 200, row: 0),
            cell(2, "foo", row: 1), cell(3, "hoge1234", x: 200, row: 1),
            cell(4, "bar", row: 2), cell(5, "fuga5678", x: 200, row: 2),
        ], [.password]) == ["3:hoge1234", "5:fuga5678"])
    }
}

@Suite struct OrganizationNameTests {
    @Test(arguments: [
        ("株式会社サンプル商事との打ち合わせ", "0:株式会社サンプル商事"),
        ("青空システム株式会社 御中", "0:青空システム株式会社"),
        ("株式会社みずいろ物産", "0:株式会社みずいろ物産"),
        ("みどり物産株式会社", "0:みどり物産株式会社"),
        ("口座名義：ド）クラフトリーフ", "0:ド）クラフトリーフ"),
        ("(有)中村工務店", "0:(有)中村工務店"),
        ("株式会社サンプル御中", "0:株式会社サンプル"),
        ("From Sample Trading Co., Ltd.", "0:From Sample Trading Co., Ltd."),
        ("Northwind Logistics LLC", "0:Northwind Logistics LLC"),
    ])
    func legalForms(text: String, expected: String) {
        #expect(show([cell(0, text, row: 0)], [.organization]) == [expected])
    }

    @Test(arguments: ["株式会社", "株式会社の設立", "Limited time offer", "会社名"])
    func notOrganization(text: String) {
        #expect(show([cell(0, text, row: 0)], [.organization]) == [])
    }

    @Test func bracketedNames() {
        let l = ["【JABC再構築】棚卸し", "RE: 【JABC Payroll report", "<仮>JABC定義", "JABCD の件", "【FAQ】更新", "[API] 仕様", "【至急】確認"]
            .enumerated().map { cell($0, $1, row: $0) }
        #expect(show(l, [.organization]) == ["0:JABC?", "1:JABC?", "2:JABC?"])
        let k = ["【ネオテック・検討依頼】", "招待: 【ネオテック】SQ", "【リマインド】", "【セミナー案内】", "【メンテナンスのお知らせ】"]
            .enumerated().map { cell($0, $1, row: $0) }
        #expect(show(k, [.organization]) == ["0:ネオテック?", "1:ネオテック?"])
    }

    @Test func truncatedEmail() {
        #expect(show([cell(0, "<support@s-secure… 2026/12/08", row: 0)], [.email]) == ["0:support@s-secure…"])
        #expect(show([cell(0, "<support@s-secure... 9:43", row: 0)], [.email]) == ["0:support@s-secure..."])
        #expect(show([cell(0, "k,watarai@example.com", row: 0)], [.email]) == ["0:k,watarai@example.com"])
        #expect(show([cell(0, "@here 確認お願いします", row: 0)], [.email]) == [])
    }

    @Test func shortNames() {
        let l = [cell(0, "みどり物産株式会社 御中", row: 0), cell(1, "株式会社サンプル商事", row: 1), cell(2, "サンプル商事の高橋です", row: 2)]
        let found = RegexDetector.detect(in: l)
        #expect(OrganizationNames.shortMentions(of: found, in: l).map { "\($0.lineID):\($0.text)" } == ["2:サンプル商事"])
    }

    @Test func neverMaskIgnoresLegalForm() {
        let d = MaskDictionary(neverMask: [.init(text: "サンプル商事")])
        #expect(d.isNeverMasked("株式会社サンプル商事", category: .organization))
        #expect(!d.isNeverMasked("株式会社サンプル", category: .organization))
    }
}
