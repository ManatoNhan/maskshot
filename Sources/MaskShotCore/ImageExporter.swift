import AppKit
import CoreGraphics
import ImageIO

/// 画像の焼き込みと書き出し。
///
/// 書き出すときは必ず新しいビットマップに描き直し（M2 以降は編集レイヤーもここで描く）、
/// メタデータを付けずにエンコードする。受け取った側がレイヤーを動かせないようにするため。
public enum ImageExporter {
    public enum ExportError: Error {
        case cannotCreateBitmap
        case cannotEncode
    }

    /// 元画像（と、あれば上に重ねる描画）を新しいビットマップに描いて 1 枚の画像にする。
    /// - Parameters:
    ///   - base: 元画像
    ///   - opaqueBackground: JPEG 用。透明部分を白で塗る
    ///   - overlay: 元画像の上に描く処理（ピクセル座標・左下原点）
    public static func render(
        base: CGImage,
        opaqueBackground: Bool = false,
        overlay: ((CGContext) -> Void)? = nil
    ) throws -> CGImage {
        let width = base.width
        let height = base.height
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else {
            throw ExportError.cannotCreateBitmap
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let cg = context.cgContext
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        if opaqueBackground {
            cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            cg.fill(rect)
        }
        cg.interpolationQuality = .none
        cg.draw(base, in: rect)
        overlay?(cg)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        guard let image = rep.cgImage else { throw ExportError.cannotCreateBitmap }
        return image
    }

    /// メタデータ（Exif・TIFF・GPS など）を付けずにエンコードする。
    public static func encode(_ image: CGImage, format: OutputFormat, jpegQuality: Double = 0.9) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, format.contentType.identifier as CFString, 1, nil
        ) else { throw ExportError.cannotEncode }

        var properties: [CFString: Any] = [:]
        if format == .jpeg {
            properties[kCGImageDestinationLossyCompressionQuality] = jpegQuality
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ExportError.cannotEncode }
        // ImageIO が自動で付ける Exif（画像サイズ）なども取り除く
        let stripped: Data?
        switch format {
        case .png: stripped = MetadataStripper.stripPNG(data as Data)
        case .jpeg: stripped = MetadataStripper.stripJPEG(data as Data)
        }
        guard let stripped else { throw ExportError.cannotEncode }
        return stripped
    }

    /// 焼き込みからエンコードまでをまとめて行う。
    public static func export(
        base: CGImage,
        format: OutputFormat,
        overlay: ((CGContext) -> Void)? = nil
    ) throws -> (image: CGImage, data: Data) {
        let flattened = try render(base: base, opaqueBackground: format == .jpeg, overlay: overlay)
        let data = try encode(flattened, format: format)
        return (flattened, data)
    }

    /// ファイルから CGImage を読み込む。
    public static func loadImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// 画面表示用のポイントサイズ（Retina の撮影なら DPI 144 → ピクセルの半分）。
    public static func pointSize(of url: URL, pixelWidth: Int, pixelHeight: Int) -> CGSize {
        var dpi: Double = 72
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let value = props[kCGImagePropertyDPIWidth] as? Double, value > 0 {
            dpi = value
        }
        let scale = dpi / 72
        return CGSize(width: Double(pixelWidth) / scale, height: Double(pixelHeight) / scale)
    }
}
