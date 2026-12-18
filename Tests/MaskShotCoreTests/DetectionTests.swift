import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import MaskShotCore

@Suite struct RegexDetectorTests {
    func line(_ text: String, id: Int = 0) -> OCRLine {
        OCRLine(id: id, text: text, box: CGRect(x: 0, y: CGFloat(id) * 20, width: 400, height: 18),
                charBoxes: Array(repeating: nil, count: text.count))
    }

    func detect(_ texts: [String]) -> [(CandidateCategory, String)] {
        let lines = texts.enumerated().map { line($1, id: $0) }
        return RegexDetector.detect(in: lines).map { ($0.category, $0.text) }
    }

    func found(_ text: String, _ category: CandidateCategory, _ expected: String) -> Bool {
        detect([text]).contains { $0.0 == category && $0.1 == expected }
    }

    @Test func email() {
        #expect(found("連絡先: taro.yamada+test@mail.example.co.jp まで", .email, "taro.yamada+test@mail.example.co.jp"))
    }

    @Test(arguments: [
        ("携帯 090-1234-5678", "090-1234-5678"),
        ("TEL 03-1234-5678", "03-1234-5678"),
        ("電話 0312345678", "0312345678"),
        ("携帯 09012345678 です", "09012345678"),
        ("+81-90-1234-5678", "+81-90-1234-5678"),
        ("+81 3 1234 5678", "+81 3 1234 5678"),
        ("０９０－１２３４－５６７８", "０９０－１２３４－５６７８"),
        ("(03)1234-5678", "(03)1234-5678"),
        ("TEL（011）207-5536", "（011）207-5536"),
        ("+81（0）45-222-1980", "+81（0）45-222-1980"),
    ])
    func phone(text: String, expected: String) {
        #expect(found(text, .phone, expected), "\(detect([text]))")
    }

    @Test(arguments: ["2026-12-11", "v1.2.3", "1234-5678", "Order 123-4567-890"])
    func notPhone(text: String) {
        #expect(!detect([text]).contains { $0.0 == .phone }, "\(detect([text]))")
    }

    @Test func postalCode() {
        #expect(found("〒100-0001 東京都千代田区", .postalCode, "〒100-0001"))
        #expect(found("〒１００－０００１", .postalCode, "〒１００－０００１"))
        // 〒なしは、住所らしい行（または隣の行）があるときだけ
        #expect(found("100-0001 東京都千代田区千代田1-1", .postalCode, "100-0001"))
        #expect(detect(["100-0001", "東京都千代田区千代田1-1"]).contains { $0.0 == .postalCode })
        #expect(!detect(["品番 100-0001"]).contains { $0.0 == .postalCode })
    }

    @Test func postalCodeUnderLabel() {
        // 区切りのない 7 桁は「郵便番号」の見出しの近くだけ
        #expect(detect(["郵便番号", "1010047"]).contains { $0.0 == .postalCode && $0.1 == "1010047" })
        #expect(!detect(["注文番号", "1010047"]).contains { $0.0 == .postalCode })
    }

    @Test func urlWithoutScheme() {
        #expect(found("komorebi.example.jp", .urlOrIP, "komorebi.example.jp"))
        #expect(found("詳しくは www2.example.co.jp/news へ", .urlOrIP, "www2.example.co.jp/news"))
        // メールアドレスのドメイン部分や、ファイル名は URL にしない
        #expect(!detect(["takagi@komorebi.example.jp"]).contains { $0.0 == .urlOrIP })
        #expect(!detect(["estimate.xlsx を送付", "index.html", "Node.js"]).contains { $0.0 == .urlOrIP })
    }

    @Test func secretPatterns() {
        // 値の途中に OCR が記号を挟んでも、行末までを値とみなす
        #expect(found("SLACK_BOT_TOKEN=XOXb-7699-4757-WCMEnBALLB5C2 （8ntJZ0YRpZ", .apiKey, "XOXb-7699-4757-WCMEnBALLB5C2 （8ntJZ0YRpZ"))
        #expect(found("DB_PASSWORD=\"s3cr3t-Pass\"", .password, "s3cr3t-Pass"))
        #expect(!detect(["PORT=3000", "KEYBOARD_LAYOUT=us"]).contains { [.apiKey, .password].contains($0.0) })
        #expect(found("-H \"Authorization: Bearer eyJhbGciOi JIUzI1NiJ9.abc\"", .apiKey, "eyJhbGciOi JIUzI1NiJ9.abc"))
        #expect(found("DATABASE_URL=postgres://app_user: Rk7#v@2mz@10.20.3.14:5432/crm", .password, "Rk7#v@2mz"))
        #expect(found("{\"email\": \"r.fujimotoeexample.com\"}", .email, "r.fujimotoeexample.com"))
    }

    @Test func wrappedEmailHead() {
        let lines = [
            OCRLine(id: 0, text: "宛先メールは invoice-receive.ac", box: CGRect(x: 0, y: 0, width: 400, height: 18),
                    charBoxes: Array(repeating: nil, count: 26)),
            OCRLine(id: 1, text: "counting-dept@ex-corp.example.jp です。", box: CGRect(x: 0, y: 22, width: 380, height: 18),
                    charBoxes: Array(repeating: nil, count: 36)),
        ]
        #expect(RegexDetector.detect(in: lines).contains { $0.category == .email && $0.text == "invoice-receive.ac" })
    }

    @Test func urlAndIP() {
        #expect(found("詳細は https://example.com/path?q=1。", .urlOrIP, "https://example.com/path?q=1"))
        #expect(found("（https://example.com/a）", .urlOrIP, "https://example.com/a"))
        #expect(found("server 192.168.10.25:8080", .urlOrIP, "192.168.10.25"))
        #expect(!detect(["version 1.2.3.4.5"]).contains { $0.0 == .urlOrIP })
        #expect(!detect(["999.1.1.1"]).contains { $0.0 == .urlOrIP })
    }

    @Test(arguments: [
        "OPENAI_API_KEY=sk-proj-abcdefghijklmnop1234567890",
        "token: ghp_abcdefghijklmnopqrstuvwxyz0123456789",
        "SLACK=xoxb-123456789012-abcdefghij",
        "AWS AKIAIOSFODNN7EXAMPLE",
        "Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.abcDEF123",
        "hash 0123456789abcdef0123456789abcdef",
    ])
    func apiKey(text: String) {
        #expect(detect([text]).contains { $0.0 == .apiKey }, "\(detect([text]))")
    }

    @Test func apiKeyKeepsWholeToken() {
        // sk- のルールと 32 文字以上のルールが重なっても、長いほう 1 件だけ
        let r = detect(["sk-proj-abcdefghijklmnopqrstuvwxyz0123456789ABCD"])
        #expect(r.count == 1)
        #expect(r.first?.1 == "sk-proj-abcdefghijklmnopqrstuvwxyz0123456789ABCD")
    }

    @Test func creditCard() {
        #expect(found("カード 4111 1111 1111 1111", .creditCard, "4111 1111 1111 1111"))
        #expect(found("4242-4242-4242-4242", .creditCard, "4242-4242-4242-4242"))
        #expect(!detect(["4111 1111 1111 1112"]).contains { $0.0 == .creditCard }) // Luhn NG
    }

    @Test func enabledCategories() {
        let lines = [line("a@example.com 090-1234-5678")]
        let r = RegexDetector.detect(in: lines, enabled: [.phone])
        #expect(r.map(\.category) == [.phone])
    }

    @Test func characterRangesAreCharacterBased() {
        let r = RegexDetector.detect(in: [line("担当：山田 090-1234-5678")])
        #expect(r.first?.range == 6..<19)
    }
}

@Suite struct CandidateTests {
    func makeImage(width: Int = 200, height: Int = 100) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 0.3, green: 0.8, blue: 0.5, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    /// 1 文字 10px の行
    func line(_ text: String, y: CGFloat = 10) -> OCRLine {
        let boxes: [CGRect?] = text.enumerated().map { i, ch in
            ch.isWhitespace ? nil : CGRect(x: 10 + CGFloat(i) * 10, y: y, width: 9, height: 14)
        }
        return OCRLine(id: 0, text: text, box: CGRect(x: 10, y: y, width: CGFloat(text.count) * 10, height: 14), charBoxes: boxes)
    }

    @Test func substringRectWithPadding() {
        let l = line("担当：山田太郎")
        let findings = [RegexDetector.Finding(lineID: 0, range: 3..<7, text: "山田太郎", category: .person)]
        let layers = CandidateBuilder.build(findings: findings, lines: [l], imageSize: CGSize(width: 200, height: 100))
        // 文字 3〜6 → x 40〜79、余白 2px
        #expect(layers.first?.rect == CGRect(x: 38, y: 8, width: 43, height: 18))
        #expect(layers.first?.candidate?.isAdopted == true)
    }

    @Test func shortCharacterBoxesUseLineHeight() {
        // 文字ごとの位置が行より低く返っても、上下は行全体を覆う
        let boxes: [CGRect?] = (0..<3).map { CGRect(x: 10 + CGFloat($0) * 10, y: 14, width: 9, height: 8) }
        let l = OCRLine(id: 0, text: "松本蓮", box: CGRect(x: 10, y: 10, width: 30, height: 14), charBoxes: boxes)
        let findings = [RegexDetector.Finding(lineID: 0, range: 0..<3, text: "松本蓮", category: .person)]
        let layers = CandidateBuilder.build(findings: findings, lines: [l], imageSize: CGSize(width: 200, height: 100))
        #expect(layers.first?.rect == CGRect(x: 8, y: 8, width: 33, height: 18))
    }

    @Test func fallsBackToWholeLine() {
        let l = OCRLine(id: 0, text: "abc", box: CGRect(x: 10, y: 10, width: 30, height: 14), charBoxes: [nil, nil, nil])
        let findings = [RegexDetector.Finding(lineID: 0, range: 1..<2, text: "b", category: .custom)]
        let layers = CandidateBuilder.build(findings: findings, lines: [l], imageSize: CGSize(width: 200, height: 100))
        #expect(layers.first?.rect == CGRect(x: 8, y: 8, width: 34, height: 18))
    }

    @Test func snapToCharacters() {
        let l = line("0123456789")
        // 文字 1〜3 の中心（x 24.5, 34.5, 44.5）をまたぐ、細い横ドラッグ → x 20〜49 に余白 2px
        let snapped = TextSnapper.snap(CGRect(x: 22, y: 16, width: 26, height: 1), lines: [l])
        #expect(snapped == CGRect(x: 18, y: 8, width: 33, height: 18))
        #expect(TextSnapper.snap(CGRect(x: 150, y: 60, width: 10, height: 10), lines: [l]) == nil)
    }

    @Test func exportBakesOnlyAdoptedCandidates() throws {
        let adopted = EditorLayer(content: .candidate(MaskCandidate(
            rect: CGRect(x: 10, y: 10, width: 20, height: 10), category: .email, source: .regex, text: "a")))
        let excluded = EditorLayer(content: .candidate(MaskCandidate(
            rect: CGRect(x: 100, y: 10, width: 20, height: 10), category: .email, source: .regex, text: "b",
            isAdopted: false)))
        let state = EditorState(image: makeImage(), layers: [adopted, excluded])
        let overlay = LayerRenderer.exportOverlay(layers: state.layers, imageHeight: state.image.height)
        let image = try ImageExporter.render(base: state.image, overlay: overlay)
        var buf = [UInt8](repeating: 0, count: 200 * 100 * 4)
        let ctx = CGContext(data: &buf, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 800,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 200, height: 100))
        func px(_ x: Int, _ y: Int) -> [UInt8] { let i = (y * 200 + x) * 4; return Array(buf[i..<(i + 4)]) }
        for y in 10..<20 { for x in 10..<30 { #expect(px(x, y) == [0, 0, 0, 255]) } }
        #expect(px(110, 15) != [0, 0, 0, 255]) // 除外した候補は焼き込まない
    }

    @Test func summaryCounts() {
        var low = MaskCandidate(rect: .zero, category: .person, confidence: .low, source: .llm, text: "x")
        let layers = [
            EditorLayer(content: .candidate(MaskCandidate(rect: .zero, category: .email, source: .regex, text: "a"))),
            EditorLayer(content: .candidate(MaskCandidate(rect: .zero, category: .email, source: .regex, text: "b", isAdopted: false))),
            EditorLayer(content: .candidate(low)),
        ]
        var state = EditorState(image: makeImage(), layers: layers)
        #expect(state.candidateSummary == CandidateSummary(adopted: 2, excluded: 1, unreviewedLow: 1))
        low.isReviewed = true
        state.layers[2] = EditorLayer(id: layers[2].id, content: .candidate(low))
        #expect(state.candidateSummary.unreviewedLow == 0)
        // 切り替えると確認済みになる
        #expect(layers[2].toggledCandidate().candidate?.isReviewed == true)
        #expect(layers[2].toggledCandidate().candidate?.isAdopted == false)
    }

    @Test func insertCandidatesAfterCrop() throws {
        // 撮影した画像の座標で届いた候補を、トリミング後の座標に直して入れる
        let annotation = EditorLayer(content: .badge(center: CGPoint(x: 60, y: 30), number: 1, radius: 5, color: .red))
        var state = try #require(EditorState(image: makeImage(), layers: [annotation])
            .cropped(to: CGRect(x: 50, y: 20, width: 100, height: 60)))
        #expect(state.cropOrigin == CGPoint(x: 50, y: 20))
        let inside = EditorLayer(content: .candidate(MaskCandidate(
            rect: CGRect(x: 60, y: 30, width: 20, height: 10), category: .email, source: .regex, text: "a")))
        let partial = EditorLayer(content: .candidate(MaskCandidate(
            rect: CGRect(x: 140, y: 30, width: 20, height: 10), category: .email, source: .regex, text: "b")))
        let outside = EditorLayer(content: .candidate(MaskCandidate(
            rect: CGRect(x: 0, y: 0, width: 10, height: 10), category: .email, source: .regex, text: "c")))
        state.insertCandidates([inside, partial, outside])
        #expect(state.layers.count == 3)
        // 候補は注釈より下に入る
        #expect(state.layers.last?.id == annotation.id)
        #expect(state.layer(inside.id)?.rect == CGRect(x: 10, y: 10, width: 20, height: 10))
        #expect(state.layer(partial.id)?.rect == CGRect(x: 90, y: 10, width: 10, height: 10))
        #expect(state.layer(outside.id) == nil)
        // 同じ候補は二重に入れない
        state.insertCandidates([inside])
        #expect(state.layers.count == 3)
    }
}

/// 実際に Vision の OCR を通す（初回はモデルの読み込みで時間がかかることがある）
@Suite struct WrappedTextTests {
    /// 1 文字 10px・行の高さ 18px の段落。x は左端の字下げ
    func detect(_ texts: [String], x: [CGFloat] = []) -> [String] {
        let lines = texts.enumerated().map { i, t in
            OCRLine(id: i, text: t, box: CGRect(x: x.indices.contains(i) ? x[i] : 0, y: CGFloat(i) * 24,
                                               width: CGFloat(t.count) * 10, height: 18), charBoxes: [])
        }
        return RegexDetector.detect(in: lines).map { "\($0.lineID):\($0.text)\($0.confidence == .low ? "?" : "")" }
    }

    @Test func joinsWrappedURL() {
        #expect(detect(["https://example.com/documents/abcdef", "ghi/view?id=123 を参照"])
            == ["0:https://example.com/documents/abcdef", "1:ghi/view?id=123"])
        // 3 行にまたがる・URL の前に文字がある
        #expect(detect(["資料 https://example.com/d/aaaaaaaaaaaa", "bbbb1bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", "ccc2/edit"])
            == ["0:https://example.com/d/aaaaaaaaaaaa", "1:bbbb1bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", "2:ccc2/edit"])
        // 英字だけの残りは low
        #expect(detect(["https://example.com/documents/abcdef", "ghijk"]).last == "1:ghijk?")
        #expect(detect(["https://example.com/documents/abc-", "def ok"]) == ["0:https://example.com/documents/abc-", "1:def?"])
    }

    @Test func doesNotJoinOrdinaryLines() {
        #expect(detect(["https://example.com/documents/abcdef", "Thanks for your help"]).count == 1)
        #expect(detect(["https://example.com/documents/abcdef", "よろしくお願いします"]).count == 1)
        #expect(detect(["https://example.com/documents/abcdef", "2026-12-14"]).count == 1)
        #expect(detect(["https://example.com/a", "v2/notes is a much longer line than the url above"]).count == 1) // 段の途中で終わる
        #expect(detect(["https://example.com/documents/abcdef", "id-123"], x: [300, 0]).count == 1) // 別の段
        #expect(detect(["https://example.com/documents/abcdef", "https://example.com/b"]).count == 2)
    }

    @Test func joinsWrappedToken() {
        #expect(detect(["sk-proj-abcdefghij0123456789abcdefghij", "klmnop456789"]).count == 2)
    }
}

@Suite struct OCRIntegrationTests {
    func renderText(_ lines: [String], scale: CGFloat = 2) -> CGImage {
        let size = NSSize(width: 700, height: 40 + CGFloat(lines.count) * 32)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.black]
        for (i, text) in lines.enumerated() {
            (text as NSString).draw(at: NSPoint(x: 20, y: size.height - 50 - CGFloat(i) * 32), withAttributes: attrs)
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage!
    }

    @Test func detectsFromRenderedImage() async throws {
        let image = renderText([
            "担当：山田太郎（株式会社サンプル）",
            "yamada@example.com 090-1234-5678",
            "〒100-0001 東京都千代田区千代田1-1",
        ])
        let lines = try await readText(image)
        #expect(lines.count >= 3)
        let findings = RegexDetector.detect(in: lines)
        let categories = Set(findings.map(\.category))
        #expect(categories.isSuperset(of: [.email, .phone, .postalCode]), "\(findings.map { ($0.category, $0.text) })")

        let layers = CandidateBuilder.build(findings: findings, lines: lines,
                                            imageSize: CGSize(width: image.width, height: image.height))
        // メールと電話は同じ行の別々の位置に出る（行全体にならない）
        let email = try #require(layers.first { $0.candidate?.category == .email }?.rect)
        let phone = try #require(layers.first { $0.candidate?.category == .phone }?.rect)
        #expect(email.maxX <= phone.minX + 4)
        #expect(abs(email.midY - phone.midY) < 10)
    }

    @Test func passwordFromRenderedImage() async throws {
        let image = renderText([
            "ログイン情報をお送りします。",
            "ID:",
            "sample-user",
            "パスワード:",
            "hogehoge",
            "初期パスワード：Ab9xkp72",
            "株式会社サンプル商事 サポート窓口",
            "パスワードは定期的に変更してください。",
        ])
        let lines = try await readText(image)
        let found = RegexDetector.detect(in: lines)
        #expect(found.filter { $0.category == .password }.map(\.text) == ["hogehoge", "Ab9xkp72"], "\(lines.map(\.text))")
        #expect(found.filter { $0.category == .organization }.map(\.text) == ["株式会社サンプル商事"], "\(lines.map(\.text))")
    }

    @Test func wrappedURLFromRenderedImage() async throws {
        let image = renderText([
            "資料はこちらです。",
            "https://docs.example.com/documents/d/1AbCdEfGhIjKlMnOp",
            "QrStUvWx234/edit?usp=sharing",
            "ご確認をお願いします。",
        ])
        let lines = try await readText(image)
        let urls = RegexDetector.detect(in: lines).filter { $0.category == .urlOrIP }
        #expect(urls.count == 2, "\(lines.map(\.text)) → \(urls.map(\.text))")
    }
}

@Suite struct MisreadEmailTests {
    @Test(arguments: [("担当 user273@example com 備考", "user273@example com"), ("taro@example co.jp", "taro@example co.jp"),
                      ("taro@mail.example,com です", "taro@mail.example,com")])
    func dotReadAsSpaceOrComma(text: String, expected: String) {
        let line = OCRLine(id: 0, text: text, box: CGRect(x: 0, y: 0, width: 400, height: 20), charBoxes: [])
        #expect(RegexDetector.detect(in: [line]).contains { $0.category == .email && $0.text == expected })
    }
    @Test(arguments: [("miyabi shiraishi <miyabicexample.com> Update README", "miyabicexample.com"),
                      ("Taro <taro.example.co.jp>", "taro.example.co.jp")])
    func atSignNotRead(text: String, expected: String) {
        let line = OCRLine(id: 0, text: text, box: CGRect(x: 0, y: 0, width: 400, height: 20), charBoxes: [])
        #expect(RegexDetector.detect(in: [line]).contains { $0.category == .email && $0.text == expected })
    }

    @Test(arguments: ["#include <stdio.h>", "see <README.md>", "<https://example.com>"])
    func otherBracketsAreNotEmail(text: String) {
        let line = OCRLine(id: 0, text: text, box: CGRect(x: 0, y: 0, width: 400, height: 20), charBoxes: [])
        #expect(!RegexDetector.detect(in: [line]).contains { $0.category == .email })
    }
}
