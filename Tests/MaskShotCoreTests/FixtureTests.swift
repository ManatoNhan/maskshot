import CoreGraphics
import Foundation
import ImageIO
import MaskShotCore
import MaskShotEvaluation
import Testing

/// ダミー画像セットでの受け入れ基準（LLM を使わない分）
@Suite struct FixtureTests {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")
    static let names = ["01-business-card", "02-invoice", "03-customers", "04-mail", "05-terminal", "06-chat"]

    func load(_ name: String) throws -> (CGImage, Fixture) {
        let json = try Data(contentsOf: Self.directory.appendingPathComponent("\(name).json"))
        return (try #require(ImageExporter.loadImage(at: Self.directory.appendingPathComponent("\(name).png"))),
                try JSONDecoder().decode(Fixture.self, from: json))
    }

    /// 書式の決まったものは全件を端まで隠し、余分な候補は出さない。書き出した画像では、その部分が完全に塗りつぶされている
    @Test(arguments: names, [1, 2] as [CGFloat]) func rulesFindEverythingAndBakeIt(name: String, pixelsPerPoint: CGFloat) async throws {
        let (image, fixture) = try load(name)
        let lines = try await readText(image, pixelsPerPoint: pixelsPerPoint)
        let layers = CandidateBuilder.build(findings: AutoMask.detect(in: lines, dictionary: MaskDictionary()), lines: lines,
                                            imageSize: CGSize(width: image.width, height: image.height))
        let score = Score.evaluate(fixture, masks: layers.compactMap(\.candidate))
        let missed = score.misses.filter { ![.person, .organization, .address].contains($0.category) }
        #expect(missed.isEmpty, "\(missed)")
        #expect(score.extras.isEmpty, "\(score.extras)")

        let data = try ImageExporter.export(base: image, format: .png,
                                            overlay: LayerRenderer.exportOverlay(layers: layers, imageHeight: image.height)).data
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let output = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var pixels = [UInt8](repeating: 1, count: output.width * output.height * 4)
        let ctx = try #require(CGContext(data: &pixels, width: output.width, height: output.height, bitsPerComponent: 8,
                                         bytesPerRow: output.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.draw(output, in: CGRect(x: 0, y: 0, width: output.width, height: output.height))
        var leaks = 0
        for layer in layers {
            let r = LayerRenderer.maskPixelRect(try #require(layer.candidate).rect)
            for y in max(0, Int(r.minY))..<min(output.height, Int(r.maxY)) {
                for x in max(0, Int(r.minX))..<min(output.width, Int(r.maxX)) {
                    let i = (y * output.width + x) * 4
                    if pixels[i] != 0 || pixels[i + 1] != 0 || pixels[i + 2] != 0 { leaks += 1 }
                }
            }
        }
        #expect(!layers.isEmpty && leaks == 0)
    }

    @Test func keepsOriginalOnlyWithPrivatePermission() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = Self.directory.appendingPathComponent("01-business-card.png")
        let a = try OriginalKeeper.keep(source, in: dir, date: Date(), template: FileNameTemplate("'a'"))
        let b = try OriginalKeeper.keep(source, in: dir, date: Date(), template: FileNameTemplate("'a'"))
        #expect(a.lastPathComponent == "a-原本.png" && b.lastPathComponent == "a-原本-2.png")
        #expect(try Data(contentsOf: a) == Data(contentsOf: source))
        #expect(try FileManager.default.attributesOfItem(atPath: a.path)[.posixPermissions] as? Int == 0o600)
        #expect(throws: (any Error).self) {
            try OriginalKeeper.keep(source, in: dir.appendingPathComponent("none"), date: Date(), template: FileNameTemplate("'a'"))
        }
    }

    @Test func warnsAboutSyncedFolders() {
        let home = URL(fileURLWithPath: "/Users/x")
        func synced(_ p: String) -> Bool { OriginalKeeper.mayBeSynced(home.appendingPathComponent(p), home: home) }
        #expect(synced("Desktop/a") && synced("Documents") && synced("Library/Mobile Documents/com~apple~CloudDocs"))
        #expect(!synced("Pictures") && !synced("DesktopOld"))
    }
}
