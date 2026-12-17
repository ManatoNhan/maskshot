import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import MaskShotCore

@Suite struct ImageExporterTests {
    /// 左半分が赤、右半分が青のテスト画像
    func makeImage(width: Int = 40, height: Int = 20) -> CGImage {
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        return ctx.makeImage()!
    }

    func pixel(_ image: CGImage, x: Int, y: Int) -> (UInt8, UInt8, UInt8, UInt8) {
        var buf = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &buf, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        // 画像の (x, y)（左上原点）を 1x1 に描く
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return (buf[0], buf[1], buf[2], buf[3])
    }

    func decode(_ data: Data) -> (CGImage, [CFString: Any]) {
        let src = CGImageSourceCreateWithData(data as CFData, nil)!
        let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        return (img, props)
    }

    @Test func pngKeepsPixelsAndSize() throws {
        let base = makeImage()
        let (_, data) = try ImageExporter.export(base: base, format: .png)
        let (decoded, _) = decode(data)
        #expect(decoded.width == 40 && decoded.height == 20)
        let left = pixel(decoded, x: 5, y: 10)
        let right = pixel(decoded, x: 35, y: 10)
        #expect(left.0 > 250 && left.2 < 5)
        #expect(right.2 > 250 && right.0 < 5)
    }

    @Test func overlayIsBakedIntoPixels() throws {
        let base = makeImage()
        // 左上 10x10 を黒で塗る（左下原点なので y = height - 10）
        let (_, data) = try ImageExporter.export(base: base, format: .png) { ctx in
            ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 10, width: 10, height: 10))
        }
        let (decoded, _) = decode(data)
        for x in 0..<10 {
            for y in 0..<10 {
                let p = pixel(decoded, x: x, y: y)
                #expect(p.0 == 0 && p.1 == 0 && p.2 == 0 && p.3 == 255)
            }
        }
        let outside = pixel(decoded, x: 5, y: 15)
        #expect(outside.0 > 250)
    }

    @Test(arguments: [OutputFormat.png, .jpeg])
    func noMetadata(format: OutputFormat) throws {
        let (_, data) = try ImageExporter.export(base: makeImage(), format: format)
        let (_, props) = decode(data)
        #expect(props[kCGImagePropertyExifDictionary] == nil)
        #expect(props[kCGImagePropertyGPSDictionary] == nil)
        #expect(props[kCGImagePropertyTIFFDictionary] == nil)
        #expect(props[kCGImagePropertyIPTCDictionary] == nil)
        #expect(data.range(of: Data("Exif".utf8)) == nil)
        #expect(data.range(of: Data("eXIf".utf8)) == nil)
    }

    @Test func pngChunksAreWhitelisted() throws {
        let (_, data) = try ImageExporter.export(base: makeImage(), format: .png)
        let types = MetadataStripper.pngChunkTypes(data)
        #expect(types.first == "IHDR" && types.last == "IEND")
        #expect(!types.contains("eXIf") && !types.contains("tEXt") && !types.contains("iTXt"))
    }

    @Test func jpegStillDecodesAfterStripping() throws {
        let (_, data) = try ImageExporter.export(base: makeImage(), format: .jpeg)
        let (decoded, _) = decode(data)
        #expect(decoded.width == 40 && decoded.height == 20)
        let left = pixel(decoded, x: 5, y: 10)
        #expect(left.0 > 200 && left.2 < 60)
    }
}
