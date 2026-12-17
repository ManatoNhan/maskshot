import Foundation

/// エンコード済みの PNG / JPEG からメタデータを取り除く。
///
/// ImageIO は何も指定しなくても画像サイズ入りの Exif を書くため、書き出した後でここを通す。
/// 色の解釈に必要な情報（sRGB・ICC プロファイル・ガンマなど）と表示密度（pHYs / JFIF）は残す。
public enum MetadataStripper {
    // MARK: PNG

    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    /// 残すチャンク（画素と色の解釈に必要なもの）。eXIf・tEXt・iTXt・zTXt・tIME などは捨てる
    private static let pngKeep: Set<String> = [
        "IHDR", "PLTE", "IDAT", "IEND", "tRNS", "cHRM", "gAMA", "iCCP", "sBIT", "sRGB", "pHYs", "cICP",
    ]

    public static func stripPNG(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, Array(bytes[0..<8]) == pngSignature else { return nil }
        var out = pngSignature
        var i = 8
        while i + 12 <= bytes.count {
            let length = Int(bytes[i]) << 24 | Int(bytes[i + 1]) << 16 | Int(bytes[i + 2]) << 8 | Int(bytes[i + 3])
            let end = i + 12 + length
            guard length >= 0, end <= bytes.count else { return nil }
            let type = String(decoding: bytes[(i + 4)..<(i + 8)], as: UTF8.self)
            if pngKeep.contains(type) {
                out.append(contentsOf: bytes[i..<end])
            }
            i = end
            if type == "IEND" { break }
        }
        return Data(out)
    }

    public static func pngChunkTypes(_ data: Data) -> [String] {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return [] }
        var types: [String] = []
        var i = 8
        while i + 12 <= bytes.count {
            let length = Int(bytes[i]) << 24 | Int(bytes[i + 1]) << 16 | Int(bytes[i + 2]) << 8 | Int(bytes[i + 3])
            types.append(String(decoding: bytes[(i + 4)..<(i + 8)], as: UTF8.self))
            i += 12 + length
        }
        return types
    }

    // MARK: JPEG

    /// APP0（JFIF）と APP2 の ICC プロファイル以外の APPn・COM セグメントを捨てる
    public static func stripJPEG(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
        var out: [UInt8] = [0xFF, 0xD8]
        var i = 2
        while i < bytes.count {
            guard bytes[i] == 0xFF else { return nil }
            var j = i
            while j < bytes.count, bytes[j] == 0xFF { j += 1 } // 埋め草の 0xFF
            guard j < bytes.count else { return nil }
            let marker = bytes[j]
            let markerStart = j - 1

            if marker == 0xDA { // SOS 以降（画像データ）はそのまま
                out.append(contentsOf: bytes[markerStart...])
                return Data(out)
            }
            if marker == 0xD9 { // EOI
                out.append(contentsOf: [0xFF, 0xD9])
                return Data(out)
            }
            if (0xD0...0xD7).contains(marker) || marker == 0x01 { // 長さを持たないマーカー
                out.append(contentsOf: [0xFF, marker])
                i = j + 1
                continue
            }
            guard j + 2 < bytes.count else { return nil }
            let length = Int(bytes[j + 1]) << 8 | Int(bytes[j + 2])
            let end = j + 1 + length
            guard length >= 2, end <= bytes.count else { return nil }
            let segment = bytes[markerStart..<end]
            let payload = bytes[(j + 3)..<end]

            let isAPP = (0xE0...0xEF).contains(marker)
            let keep: Bool
            if marker == 0xFE {
                keep = false
            } else if isAPP {
                keep = (marker == 0xE0 && payload.starts(with: Array("JFIF".utf8)))
                    || (marker == 0xE2 && payload.starts(with: Array("ICC_PROFILE".utf8)))
            } else {
                keep = true
            }
            if keep { out.append(contentsOf: segment) }
            i = end
        }
        return Data(out)
    }
}
