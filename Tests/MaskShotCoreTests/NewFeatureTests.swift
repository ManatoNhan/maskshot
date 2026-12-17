import CoreGraphics
import Foundation
import Testing
@testable import MaskShotCore

private func candidate(_ text: String, _ category: CandidateCategory, x: CGFloat = 0, y: CGFloat,
                       adopted: Bool = true) -> EditorLayer {
    EditorLayer(content: .candidate(MaskCandidate(
        rect: CGRect(x: x, y: y, width: 80, height: 20), category: category, source: .llm, text: text, isAdopted: adopted)))
}

@Suite struct MaskLabelerTests {
    @Test func sameTextGetsSameLetter() {
        let layers = [
            candidate("山田 太郎", .person, y: 10),
            candidate("佐藤 花子", .person, y: 40),
            candidate("山田　太郎", .person, y: 70), // 全角空白でも同じ人
            candidate("株式会社アオバ", .organization, y: 100),
            candidate("アオバ", .organization, y: 130), // 「株式会社」の有無は同じ会社
            candidate("hoge@example.com", .email, y: 160),
            candidate("除外した人", .person, y: 190, adopted: false),
        ]
        let labels = MaskLabeler.labels(for: layers)
        #expect(labels[layers[0].id] == "人名A")
        #expect(labels[layers[1].id] == "人名B")
        #expect(labels[layers[2].id] == "人名A")
        #expect(labels[layers[3].id] == "社名A")
        #expect(labels[layers[4].id] == "社名A")
        #expect(labels[layers[5].id] == "メールA")
        #expect(labels[layers[6].id] == nil)
    }

    @Test func lettersAreAssignedTopToBottomThenLeftToRight() {
        let layers = [
            candidate("C", .person, x: 0, y: 100),
            candidate("B", .person, x: 200, y: 12), // 同じ行（少しずれていても）なら左から
            candidate("A", .person, x: 0, y: 10),
        ]
        let labels = MaskLabeler.labels(for: layers)
        #expect(labels[layers[2].id] == "人名A")
        #expect(labels[layers[1].id] == "人名B")
        #expect(labels[layers[0].id] == "人名C")
    }

    @Test func letterSequence() {
        #expect(MaskLabeler.letters(0) == "A")
        #expect(MaskLabeler.letters(25) == "Z")
        #expect(MaskLabeler.letters(26) == "AA")
        #expect(MaskLabeler.letters(27) == "AB")
    }

    @Test func labelIsDrawnInsideTheMaskOnly() throws {
        let tests = EditorTests()
        let base = tests.makeImage(width: 300, height: 120)
        let wide = candidate("山田", .person, x: 20, y: 20)
        var c = wide.candidate!
        c.rect = CGRect(x: 20, y: 20, width: 200, height: 40)
        let layer = EditorLayer(id: wide.id, content: .candidate(c))
        let tiny = EditorLayer(content: .candidate(MaskCandidate(
            rect: CGRect(x: 20, y: 90, width: 30, height: 6), category: .person, source: .llm, text: "佐藤")))
        let layers = [layer, tiny]
        let labels = MaskLabeler.labels(for: layers)
        let image = try ImageExporter.render(
            base: base, overlay: LayerRenderer.exportOverlay(layers: layers, imageHeight: base.height, labels: labels))
        let px = tests.pixels(image)
        func at(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
            let i = (y * image.width + x) * 4
            return (px[i], px[i + 1], px[i + 2])
        }
        // 大きなマスクの中には白い文字がある
        var white = 0, other = 0
        for y in 20..<60 { for x in 20..<220 {
            let p = at(x, y)
            if p.0 > 200 && p.1 > 200 && p.2 > 200 { white += 1 }
            // 黒・白・その中間の灰色以外（元の画像の色）は出てはいけない
            if !(p.0 == p.1 && p.1 == p.2) { other += 1 }
        } }
        #expect(white > 20)
        #expect(other == 0)
        // 小さすぎるマスクには書かない（黒一色）
        for y in 90..<96 { for x in 20..<50 { #expect(at(x, y) == (0, 0, 0)) } }
        // マスクの外は元のまま
        let original = tests.pixels(base)
        for (x, y) in [(10, 10), (250, 40), (100, 75)] {
            let i = (y * image.width + x) * 4
            #expect(px[i] == original[i] && px[i + 1] == original[i + 1])
        }
    }
}

@Suite struct FrameLayerTests {
    let frame = EditorLayer(content: .frame(rect: CGRect(x: 20, y: 20, width: 60, height: 40), color: .red, lineWidth: 4))

    @Test func hitOnlyOnTheLine() {
        #expect(LayerRenderer.hitTest([frame], at: CGPoint(x: 21, y: 40), tolerance: 1) != nil)
        #expect(LayerRenderer.hitTest([frame], at: CGPoint(x: 50, y: 58), tolerance: 1) != nil)
        #expect(LayerRenderer.hitTest([frame], at: CGPoint(x: 50, y: 40), tolerance: 1) == nil)
        #expect(LayerRenderer.hitTest([frame], at: CGPoint(x: 5, y: 5), tolerance: 1) == nil)
    }

    @Test func editsKeepItAFrame() {
        let moved = frame.translated(by: CGVector(dx: 5, dy: 7)).withLineWidth(8).withColor(.blue).withRect(CGRect(x: 0, y: 0, width: 30, height: 30))
        guard case .frame(let r, let c, let w) = moved.content else { Issue.record("枠でなくなった"); return }
        #expect(r == CGRect(x: 0, y: 0, width: 30, height: 30))
        #expect(c == .blue)
        #expect(w == 8)
        #expect(!moved.isMask)
        #expect(frame.lineWidth == 4)
    }

    @Test func drawsLineInsideTheRect() throws {
        let tests = EditorTests()
        let base = tests.makeImage()
        let image = try ImageExporter.render(
            base: base, overlay: LayerRenderer.exportOverlay(layers: [frame], imageHeight: base.height))
        let px = tests.pixels(image), original = tests.pixels(base)
        func same(_ x: Int, _ y: Int) -> Bool {
            let i = (y * image.width + x) * 4
            return px[i] == original[i] && px[i + 1] == original[i + 1] && px[i + 2] == original[i + 2]
        }
        func red(_ x: Int, _ y: Int) -> Bool {
            let i = (y * image.width + x) * 4
            return px[i] > 200 && px[i + 1] < 60
        }
        #expect(red(21, 40) && red(78, 40) && red(50, 21) && red(50, 58))
        #expect(same(50, 40))  // 中は元のまま
        #expect(same(18, 40) && same(82, 40)) // 外にはみ出さない
    }
}

@Suite struct SharedDictionaryTests {
    @Test func personalChoicesWin() {
        var personal = MaskDictionary()
        personal.addAlways("自分の取引先")
        personal.addNever("アオバ運輸")
        personal.addAlways("共有では隠さない名前")
        let shared = MaskDictionary(
            alwaysMask: [.init(text: "アオバ運輸"), .init(text: "ひなた保育園", category: .organization), .init(text: "自分の取引先")],
            neverMask: [.init(text: "共有では隠さない名前"), .init(text: "画面のラベル")])
        let combined = MaskDictionary.combined(personal: personal, shared: shared)
        let always = combined.alwaysMask.map(\.text)
        let never = combined.neverMask.map(\.text)
        #expect(always.contains("ひなた保育園"))
        #expect(!always.contains("アオバ運輸"))          // 自分で「隠さない」にした
        #expect(always.filter { $0 == "自分の取引先" }.count == 1) // 重ねない
        #expect(never.contains("画面のラベル"))
        #expect(!never.contains("共有では隠さない名前"))   // 自分で「常に隠す」にした
        #expect(combined.isNeverMasked("アオバ運輸"))
        #expect(MaskDictionary.combined(personal: personal, shared: nil) == personal)
    }

    @Test func sharedEntriesDetect() {
        let shared = MaskDictionary(alwaysMask: [.init(text: "ひなた保育園", category: .organization)])
        let combined = MaskDictionary.combined(personal: MaskDictionary(), shared: shared)
        let text = "連絡先：ひなた保育園 園長"
        let line = OCRLine(id: 0, text: text, box: CGRect(x: 0, y: 0, width: 300, height: 20), charBoxes: Array(repeating: nil, count: text.count))
        let found = combined.detect(in: [line])
        #expect(found.map(\.text) == ["ひなた保育園"])
        #expect(found.first?.category == .organization)
    }
}

@Suite struct SetupTests {
    @Test func recommendedModelByMemory() {
        let gb: UInt64 = 1_073_741_824
        #expect(LLMConfig.recommendedModel(memoryBytes: 96 * gb) == LLMConfig.defaultModel)
        #expect(LLMConfig.recommendedModel(memoryBytes: 32 * gb) == LLMConfig.defaultModel)
        #expect(LLMConfig.recommendedModel(memoryBytes: 24 * gb) == "qwen3:8b")
        #expect(LLMConfig.recommendedModel(memoryBytes: 16 * gb) == "qwen3:8b")
        #expect(LLMConfig.recommendedModel(memoryBytes: 8 * gb) == "qwen3:4b")
    }

    @Test func ollamaBaseURL() {
        #expect(LLMConfig().ollamaBaseURL?.absoluteString == "http://localhost:11434/")
        #expect(LLMConfig(endpoint: "http://127.0.0.1:11434/v1/").ollamaBaseURL?.appendingPathComponent("api/tags").absoluteString
                == "http://127.0.0.1:11434/api/tags")
        #expect(LLMConfig(endpoint: "nonsense").ollamaBaseURL == nil)
    }

    @Test func sameAreaMode() {
        #expect(CaptureMode.sameArea.screencaptureArguments == nil)
        let keys = CaptureMode.allCases.map { Shortcut.defaultShortcut(for: $0).keyCode }
        #expect(Set(keys).count == keys.count)
    }
}

@Suite struct PDFPagesTests {
    /// ページごとに大きさと塗りを変えた PDF。2 ページ目は横長、3 ページ目は 90 度回転
    func makePDF() throws -> URL {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../.build/pdf-test-\(UUID().uuidString).pdf").standardizedFileURL
        var media = CGRect(x: 0, y: 0, width: 200, height: 300)
        let ctx = try #require(CGContext(url as CFURL, mediaBox: &media, nil))
        for (i, size) in [CGSize(width: 200, height: 300), CGSize(width: 300, height: 200), CGSize(width: 200, height: 300)].enumerated() {
            var box = CGRect(origin: .zero, size: size)
            var info: [CFString: Any] = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)]
            if i == 2 { info["Rotate" as CFString] = 90 }
            ctx.beginPDFPage(info as CFDictionary)
            // 左下に黒い四角（ページの向きを確かめる）
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }

    @Test func renderStacksPagesAndRoundTrips() throws {
        let url = try makePDF()
        defer { try? FileManager.default.removeItem(at: url) }
        let doc = try PDFPages.open(url)
        #expect(doc.numberOfPages == 3)
        let r = try PDFPages.render(doc, pages: 1...3, scale: 2)
        #expect(r.pages.count == 3)
        #expect(r.pages[0].rect == CGRect(x: 100, y: 0, width: 400, height: 600))  // 幅 600 の中央
        #expect(r.pages[1].rect == CGRect(x: 0, y: 624, width: 600, height: 400))
        #expect(r.image.width == 600)
        #expect(r.image.height == 600 + 400 + 400 + 2 * PDFPages.gap) // 3 ページ目は回転して横長

        // 1 ページ目の左下（画像では左下寄り）は黒、右上は白
        let px = EditorTests().pixels(r.image)
        func gray(_ x: Int, _ y: Int) -> UInt8 { px[(y * r.image.width + x) * 4] }
        #expect(gray(110, 590) < 30)
        #expect(gray(490, 10) > 230)
        // すき間は灰色
        #expect((180...230).contains(gray(300, 610)))

        // 書き戻すと、ページ数と大きさ（ポイント）がそろう
        let data = try #require(PDFPages.makePDF(from: r.image, pages: r.pages, pixelsPerPoint: 2))
        let back = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        #expect(back.numberOfPages == 3)
        #expect(back.page(at: 1)?.getBoxRect(.mediaBox).size == CGSize(width: 200, height: 300))
        #expect(back.page(at: 2)?.getBoxRect(.mediaBox).size == CGSize(width: 300, height: 200))
        #expect(back.page(at: 3)?.getBoxRect(.mediaBox).size == CGSize(width: 300, height: 200)) // 回転を反映
        // 書き出した PDF には文字のデータがない（画像だけ）
        #expect(!String(decoding: data, as: UTF8.self).contains("/Font"))
    }

    @Test func croppedPagesFollowTheCrop() {
        let pages = [PDFPages.Page(rect: CGRect(x: 0, y: 0, width: 100, height: 100), number: 1),
                     PDFPages.Page(rect: CGRect(x: 0, y: 124, width: 100, height: 100), number: 2)]
        let cropped = PDFPages.pages(pages, croppedAt: CGPoint(x: 10, y: 150), imageSize: CGSize(width: 80, height: 60))
        #expect(cropped == [PDFPages.Page(rect: CGRect(x: 0, y: 0, width: 80, height: 60), number: 2)])
    }

    @Test func chunksSplitLongDocuments() {
        let a4 = CGSize(width: 595, height: 842)
        let chunks = PDFPages.chunks(pageCount: 45, scale: 2, sizes: { _ in a4 })
        #expect(chunks.first?.lowerBound == 1)
        #expect(chunks.last?.upperBound == 45)
        for (a, b) in zip(chunks, chunks.dropFirst()) { #expect(a.upperBound + 1 == b.lowerBound) }
        for c in chunks {
            #expect(c.count <= PDFPages.pagesPerEditor)
            #expect(c.count * (1684 + PDFPages.gap) <= PDFPages.maxHeight)
        }
        #expect(PDFPages.chunks(pageCount: 3, scale: 2, sizes: { _ in a4 }) == [1...3])
        #expect(PDFPages.chunks(pageCount: 0, scale: 2, sizes: { _ in a4 }).isEmpty)
    }
}
