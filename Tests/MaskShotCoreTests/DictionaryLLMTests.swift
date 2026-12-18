import CoreGraphics
import Foundation
import Testing
@testable import MaskShotCore

private func lines(_ texts: [String]) -> [OCRLine] {
    texts.enumerated().map { i, t in
        OCRLine(id: i, text: t, box: CGRect(x: 0, y: CGFloat(i) * 20, width: 400, height: 18),
                charBoxes: Array(repeating: nil, count: t.count))
    }
}

@Suite struct TextMatcherTests {
    @Test(arguments: [
        ("山田太郎", "担当：山田 太郎（営業）", "山田 太郎"),
        ("Yamada", "From: YAMADA Taro", "YAMADA"),
        ("ＡＢＣ商事", "ABC商事 御中", "ABC商事"),
        ("林", "林様", "林"),
        ("佐藤健一", "佐藤 健ー", "佐藤 健ー"), // OCR が「一」を横棒と読み違えた
        ("Tanaka, Misaki", "Tanaka,Misaki  12:30", "Tanaka,Misaki"),
    ])
    func matches(term: String, text: String, expected: String) {
        let chars = Array(text)
        #expect(TextMatcher.occurrences(of: term, in: text).map { String(chars[$0]) } == [expected])
    }

    @Test(arguments: [("Abe", "Label"), ("Oki", "radio king"), ("林", "森林公園"), ("", "abc"), ("長い語", "短")])
    func noMatch(term: String, text: String) {
        #expect(TextMatcher.occurrences(of: term, in: text).isEmpty)
    }
}

@Suite struct MaskDictionaryTests {
    @Test func aliasesAndRegex() {
        let d = MaskDictionary(alwaysMask: [
            .init(text: "山田", aliases: ["Yamada"], category: .person),
            .init(text: "PJ-\\d{4}", isRegex: true),
            .init(text: "(", isRegex: true), // 壊れた正規表現は無視する
        ])
        let f = d.detect(in: lines(["山田 太郎", "yamada taro", "案件 PJ-1234 の件"]))
        #expect(f.map(\.text) == ["山田", "yamada", "PJ-1234"])
        #expect(f.map(\.category) == [.person, .person, .custom])
        #expect(f.allSatisfy { $0.source == .dictionary })
        #expect(!d.alwaysMask[2].isValid)
    }

    @Test func neverMatchesWholeTextOnly() {
        let d = MaskDictionary(neverMask: [.init(text: "氏名")])
        #expect(d.isNeverMasked("氏 名"))
        #expect(!d.isNeverMasked("氏名 山田"))
    }

    @Test func addMovesBetweenLists() {
        var d = MaskDictionary()
        d.addAlways(" サンプル商事 "); d.addAlways("サンプル商事")
        #expect(d.alwaysMask.map(\.text) == ["サンプル商事"])
        d.addNever("サンプル商事")
        #expect(d.alwaysMask.isEmpty && d.neverMask.count == 1)
        d.addAlways("サンプル商事")
        #expect(d.alwaysMask.count == 1 && d.neverMask.isEmpty)
    }

    @Test func saveLoadMerge() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let d = MaskDictionary(alwaysMask: [.init(text: "A社", aliases: ["A Inc."])], neverMask: [.init(text: "住所")])
        try d.save(to: url)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(try MaskDictionary.load(from: url) == d)
        var m = d
        m.merge(d)
        #expect(m == d)
        let minimal = try JSONDecoder().decode(MaskDictionary.self, from: Data(#"{"alwaysMask":[{"text":"B社"}]}"#.utf8))
        #expect(minimal.alwaysMask[0].category == .custom)
    }
}

@Suite struct LLMProtocolTests {
    let json = #"{"person":["Yu Mugishita","山\"田"],"organization":[],"address":["港区1-1"],"uncertain":{"person":["林"],"organization":["A, B}"],"address":[]}}"#

    @Test func streamParserIsIndependentOfChunking() {
        let expected = [
            LLMItem(text: "Yu Mugishita", category: .person, confidence: .high),
            LLMItem(text: "山\"田", category: .person, confidence: .high),
            LLMItem(text: "港区1-1", category: .address, confidence: .high),
            LLMItem(text: "林", category: .person, confidence: .low),
            LLMItem(text: "A, B}", category: .organization, confidence: .low),
        ]
        for size in [1, 3, 1000] {
            var p = LLMStreamParser()
            var got: [LLMItem] = []
            var rest = Substring(json)
            while !rest.isEmpty { got += p.feed(String(rest.prefix(size))); rest = rest.dropFirst(size) }
            #expect(got == expected)
            #expect(p.isComplete)
        }
        var cut = LLMStreamParser()
        #expect(cut.feed(String(json.prefix(30))).count == 1)
        #expect(!cut.isComplete)
        var bad = LLMStreamParser()
        #expect(bad.feed("わかりません \"山田\"").isEmpty)
        #expect(!bad.isComplete)
    }

    @Test func inputMasksKnownAndDeduplicates() {
        let l = lines(["山田 a@example.com", "12:30", "件名", "件名"])
        let known = RegexDetector.detect(in: l)
        #expect(LLMProtocol.inputLines(l, known: known) == ["山田 ■", "件名"])
        #expect(LLMProtocol.chunks(Array(repeating: "x", count: 301)).map(\.count) == [150, 150, 1])
    }

    @Test func locateValidates() {
        let l = lines(["Mugishita Yu  件名", "担当 mugishita yu", "氏名"])
        let d = MaskDictionary(neverMask: [.init(text: "氏名")])
        func locate(_ t: String, known: [Finding] = []) -> [Finding] {
            LLMProtocol.locate(LLMItem(text: t, category: .person, confidence: .low), in: l, known: known, dictionary: d)
        }
        let f = locate("Mugishita Yu")
        #expect(f.map(\.lineID) == [0, 1])
        #expect(f.allSatisfy { $0.source == .llm && $0.confidence == .low })
        #expect(locate("存在しない名前").isEmpty) // 作り話は捨てる
        #expect(locate("氏名").isEmpty) // 隠さないリスト
        #expect(locate("Mugishita Yu", known: f).isEmpty) // 検出済み
    }

    @Test func numbersAreNotNames() {
        let l = lines(["M10065  佐藤 蓮", "ルーム 3F", "山田太一 森一郎 渡辺健二"])
        for name in ["山田太一", "森一郎", "渡辺健二"] { // 漢数字は名前に使う
            #expect(!LLMProtocol.locate(LLMItem(text: name, category: .person, confidence: .high), in: l, known: [],
                                        dictionary: MaskDictionary()).isEmpty, "\(name)")
        }
        #expect(LLMProtocol.locate(LLMItem(text: "Ｍ１００６５", category: .person, confidence: .high),
                                   in: lines(["Ｍ１００６５"]), known: [], dictionary: MaskDictionary()).isEmpty)
        #expect(LLMProtocol.locate(LLMItem(text: "M10065", category: .person, confidence: .high), in: l, known: [],
                                   dictionary: MaskDictionary()).isEmpty)
        #expect(!LLMProtocol.locate(LLMItem(text: "佐藤 蓮", category: .person, confidence: .high), in: l, known: [],
                                    dictionary: MaskDictionary()).isEmpty)
    }

    @Test func departmentsAreNotMasked() {
        for t in ["営業1課", "開発部", "経理部", "情報システム室", "Sales Department", "Sales Dept."] {
            #expect(LLMProtocol.isDepartment(t), "\(t)")
        }
        for t in ["株式会社サンプル 経理部", "サンプル商事株式会社", "Acme Inc. Sales Department", "国立がん研究センター", "あおぞら台信用金庫"] {
            #expect(!LLMProtocol.isDepartment(t), "\(t)")
        }
    }

    @Test func commonWordsAreNotMasked() {
        let l = lines(["商談中 契約済 Slack Google Workspace", "株式会社サンプル 御中", "山田様"])
        func found(_ t: String, _ c: CandidateCategory) -> [String] {
            LLMProtocol.locate(LLMItem(text: t, category: c, confidence: .high), in: l, known: [], dictionary: MaskDictionary()).map(\.text)
        }
        for t in ["商談中", "契約済", "Slack", "Google Workspace", "御中"] {
            #expect(found(t, .person).isEmpty && found(t, .organization).isEmpty, "\(t)")
        }
        #expect(found("株式会社サンプル 御中", .organization) == ["株式会社サンプル"])
        #expect(found("山田様", .person) == ["山田"])
    }

    @Test func pathsAreNotNames() {
        let l = lines(["~/work/api $ git log", "cd /var/log/app"])
        for t in ["~/work/api", "/var/log/app"] {
            #expect(LLMProtocol.locate(LLMItem(text: t, category: .address, confidence: .low), in: l, known: [],
                                       dictionary: MaskDictionary()).isEmpty)
        }
    }

    @Test(arguments: [("佐藤 健-", "佐藤 健-"), ("佐藤 健 —  件名", "佐藤 健 —"), ("佐藤 健-営業", "佐藤 健"), ("佐藤 健", "佐藤 健")])
    func misreadTrailingOne(text: String, expected: String) {
        let f = LLMProtocol.locate(LLMItem(text: "佐藤 健", category: .person, confidence: .high), in: lines([text]),
                                   known: [], dictionary: MaskDictionary())
        #expect(f.map(\.text) == [expected])
    }

    @Test func requestIsDeterministicAndWarmUpHasNoContent() throws {
        let one = try LLMProtocol.requestBody(model: "m", lines: ["a"], hints: [])
        for _ in 0..<5 { #expect(try LLMProtocol.requestBody(model: "m", lines: ["a"], hints: []) == one) }
        #expect(!LLMClient().isWarm(LLMConfig()))
    }

    @Test func config() {
        #expect(LLMConfig().isLocal)
        #expect(LLMConfig(endpoint: "http://127.0.0.1:1/v1").isLocal)
        #expect(!LLMConfig(endpoint: "http://localhost.example.com/v1").isLocal)
        #expect(!LLMConfig(endpoint: "http://localhost@example.com/v1").isLocal)
        #expect(LLMConfig(endpoint: "abc").chatURL == nil)
    }

    @Test func notRunning() async {
        await #expect(throws: LLMError.notRunning) {
            try await LLMClient.shared.classify(lines: ["a"], hints: [], config: LLMConfig(endpoint: "http://127.0.0.1:9/v1")) { _ in }
        }
    }
}
