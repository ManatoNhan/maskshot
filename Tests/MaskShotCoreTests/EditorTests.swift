import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import MaskShotCore

@Suite struct EditorTests {
    /// グラデーションの入ったテスト画像（どの画素も黒・赤ではない）
    func makeImage(width: Int = 120, height: Int = 80) -> CGImage {
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for x in 0..<width {
            ctx.setFillColor(red: 0.2 + 0.6 * CGFloat(x) / CGFloat(width), green: 0.7, blue: 0.4, alpha: 1)
            ctx.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }
        return ctx.makeImage()!
    }

    /// RGBA の画素配列（左上原点）
    func pixels(_ image: CGImage) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(
            data: &buf, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buf
    }

    func export(_ state: EditorState) throws -> CGImage {
        let overlay = LayerRenderer.exportOverlay(layers: state.layers, imageHeight: state.image.height)
        let data = try ImageExporter.export(base: state.image, format: .png, overlay: overlay).data
        let src = CGImageSourceCreateWithData(data as CFData, nil)!
        return CGImageSourceCreateImageAtIndex(src, 0, nil)!
    }

    // 受け入れ基準：マスク部分の画素がすべて指定色になっている
    @Test(arguments: [RGBAColor.black, RGBAColor.white, RGBAColor(red: 1, green: 0, blue: 0)])
    func maskPixelsAreExactlyTheColor(color: RGBAColor) throws {
        // 小数の座標でも、覆う画素はすべて指定色になる
        let rect = CGRect(x: 10.4, y: 5.6, width: 30.3, height: 12.2)
        let state = EditorState(image: makeImage(), layers: [EditorLayer(content: .mask(rect: rect, color: color))])
        let out = try export(state)
        #expect(out.width == 120 && out.height == 80)
        let px = pixels(out)
        let expected = [UInt8(color.red * 255), UInt8(color.green * 255), UInt8(color.blue * 255), 255]
        let covered = LayerRenderer.maskPixelRect(rect)
        #expect(covered == CGRect(x: 10, y: 5, width: 31, height: 13))
        for y in Int(covered.minY)..<Int(covered.maxY) {
            for x in Int(covered.minX)..<Int(covered.maxX) {
                let i = (y * out.width + x) * 4
                #expect(Array(px[i..<(i + 4)]) == expected, "(\(x), \(y))")
            }
        }
        // マスクの外は元の画素のまま
        let i = (40 * out.width + 100) * 4
        #expect(px[i + 1] > 170 && px[i + 1] < 190)
    }

    @Test func maskIsTopLeftOrigin() throws {
        // 左上 10x10 を塗ったら、左上原点で (0..9, 0..9) が黒
        let state = EditorState(image: makeImage(),
                                layers: [EditorLayer(content: .mask(rect: CGRect(x: 0, y: 0, width: 10, height: 10), color: .black))])
        let px = pixels(try export(state))
        #expect(px[0] == 0 && px[1] == 0 && px[2] == 0)
        let bottomLeft = ((79) * 120 + 0) * 4
        #expect(px[bottomLeft + 1] > 100)
    }

    @Test func annotationsAreBaked() throws {
        let layers = [
            EditorLayer(content: .arrow(start: CGPoint(x: 10, y: 40), end: CGPoint(x: 100, y: 40), color: .blue, lineWidth: 6)),
            EditorLayer(content: .badge(center: CGPoint(x: 60, y: 20), number: 1, radius: 10, color: .red)),
            EditorLayer(content: .text(TextAnnotation(origin: CGPoint(x: 5, y: 50), text: "日本語", fontSize: 14,
                                                      color: .black, hasBackground: true))),
        ]
        let original = pixels(makeImage())
        let px = pixels(try export(EditorState(image: makeImage(), layers: layers)))
        func changed(_ x: Int, _ y: Int) -> Bool {
            let i = (y * 120 + x) * 4
            return Array(px[i..<(i + 3)]) != Array(original[i..<(i + 3)])
        }
        #expect(changed(40, 40))   // 矢印の軸
        #expect(changed(60, 20))   // 丸印
        #expect(changed(7, 52))    // テキストの背景
        #expect(!changed(110, 75)) // 何もないところ
    }

    @Test func cropDiscardsOutsideAndClipsMasks() throws {
        let inside = EditorLayer(content: .badge(center: CGPoint(x: 30, y: 30), number: 1, radius: 5, color: .red))
        let outside = EditorLayer(content: .badge(center: CGPoint(x: 110, y: 70), number: 2, radius: 5, color: .red))
        let partialMask = EditorLayer(content: .mask(rect: CGRect(x: 40, y: 10, width: 40, height: 10), color: .black))
        let outsideMask = EditorLayer(content: .mask(rect: CGRect(x: 90, y: 60, width: 10, height: 10), color: .black))
        let state = EditorState(image: makeImage(), layers: [inside, outside, partialMask, outsideMask])

        let cropped = try #require(state.cropped(to: CGRect(x: 20, y: 5, width: 40.4, height: 40)))
        #expect(cropped.image.width == 41 && cropped.image.height == 40) // integral で外側に丸める
        #expect(cropped.layers.map(\.id) == [inside.id, partialMask.id])
        #expect(cropped.layers[0].content == .badge(center: CGPoint(x: 10, y: 25), number: 1, radius: 5, color: .red))
        #expect(cropped.layers[1].content == .mask(rect: CGRect(x: 20, y: 5, width: 21, height: 10), color: .black))
    }

    @Test func cropOutsideImageReturnsNil() {
        let state = EditorState(image: makeImage())
        #expect(state.cropped(to: CGRect(x: 500, y: 500, width: 10, height: 10)) == nil)
    }

    @Test func nextBadgeNumberIsPerColor() {
        var state = EditorState(image: makeImage())
        #expect(state.nextBadgeNumber(for: .red) == 1)
        for n in 1...3 {
            state.layers.append(EditorLayer(content: .badge(center: .zero, number: n, radius: 5, color: .red)))
        }
        #expect(state.nextBadgeNumber(for: .red) == 4)
        // 黄色はまた 1 から
        #expect(state.nextBadgeNumber(for: .yellow) == 1)
        state.layers.append(EditorLayer(content: .badge(center: .zero, number: 1, radius: 5, color: .yellow)))
        #expect(state.nextBadgeNumber(for: .yellow) == 2)
        #expect(state.nextBadgeNumber(for: .red) == 4)
    }

    @Test func withBadgeNumber() {
        let badge = EditorLayer(content: .badge(center: .zero, number: 2, radius: 5, color: .red))
        #expect(badge.withBadgeNumber(7).content == .badge(center: .zero, number: 7, radius: 5, color: .red))
        #expect(badge.withBadgeNumber(0).content == .badge(center: .zero, number: 1, radius: 5, color: .red))
        let mask = EditorLayer(content: .mask(rect: .zero, color: .black))
        #expect(mask.withBadgeNumber(3) == mask)
    }

    @Test func snap45() {
        let s = CGPoint(x: 0, y: 0)
        let horizontal = EditorGeometry.snap45(from: s, to: CGPoint(x: 100, y: 10))
        #expect(abs(horizontal.y) < 0.001 && abs(horizontal.x - hypot(100, 10)) < 0.001)
        let diagonal = EditorGeometry.snap45(from: s, to: CGPoint(x: 50, y: 45))
        #expect(abs(diagonal.x - diagonal.y) < 0.001)
    }

    @Test func resizeNormalizes() {
        let r = CGRect(x: 10, y: 10, width: 20, height: 20)
        #expect(EditorGeometry.resize(r, handle: .bottomRight, to: CGPoint(x: 50, y: 40)) == CGRect(x: 10, y: 10, width: 40, height: 30))
        // 反対側まで引っぱると反転して正規化される
        #expect(EditorGeometry.resize(r, handle: .right, to: CGPoint(x: 0, y: 99)) == CGRect(x: 0, y: 10, width: 10, height: 20))
    }

    @Test func hitTestPrefersTopmost() {
        let bottom = EditorLayer(content: .mask(rect: CGRect(x: 0, y: 0, width: 50, height: 50), color: .black))
        let top = EditorLayer(content: .mask(rect: CGRect(x: 20, y: 20, width: 50, height: 50), color: .red))
        let arrow = EditorLayer(content: .arrow(start: CGPoint(x: 100, y: 0), end: CGPoint(x: 100, y: 50), color: .red, lineWidth: 4))
        let layers = [bottom, top, arrow]
        #expect(LayerRenderer.hitTest(layers, at: CGPoint(x: 30, y: 30), tolerance: 0)?.id == top.id)
        #expect(LayerRenderer.hitTest(layers, at: CGPoint(x: 5, y: 5), tolerance: 0)?.id == bottom.id)
        #expect(LayerRenderer.hitTest(layers, at: CGPoint(x: 103, y: 25), tolerance: 2)?.id == arrow.id)
        #expect(LayerRenderer.hitTest(layers, at: CGPoint(x: 90, y: 90), tolerance: 2) == nil)
    }

    @Test func colorChangeKeepsMaskOpaque() {
        let mask = EditorLayer(content: .mask(rect: .zero, color: .black))
        let changed = mask.withColor(RGBAColor(red: 1, green: 0, blue: 0, alpha: 0.3))
        #expect(changed.color.alpha == 1)
    }
}
