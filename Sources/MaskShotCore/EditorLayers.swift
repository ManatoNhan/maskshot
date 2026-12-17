import CoreGraphics
import Foundation

/// 色（デバイス RGB）。焼き込み時に画素値が指定どおりになるよう、色空間を固定する。
public struct RGBAColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var cgColor: CGColor {
        CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(),
                components: [CGFloat(red), CGFloat(green), CGFloat(blue), CGFloat(alpha)])!
    }

    public var opaque: RGBAColor { RGBAColor(red: red, green: green, blue: blue, alpha: 1) }

    /// 明るい色か（文字の背景色を決めるのに使う）
    public var isLight: Bool { 0.299 * red + 0.587 * green + 0.114 * blue > 0.6 }

    public static let black = RGBAColor(red: 0, green: 0, blue: 0)
    public static let white = RGBAColor(red: 1, green: 1, blue: 1)
    public static let gray = RGBAColor(red: 0.5, green: 0.5, blue: 0.5)
    public static let red = RGBAColor(red: 0.90, green: 0.13, blue: 0.13)
    public static let orange = RGBAColor(red: 1.0, green: 0.55, blue: 0.0)
    public static let yellow = RGBAColor(red: 1.0, green: 0.84, blue: 0.0)
    public static let green = RGBAColor(red: 0.13, green: 0.65, blue: 0.27)
    public static let blue = RGBAColor(red: 0.10, green: 0.42, blue: 0.95)

    /// パレット（名前付き）
    public static let palette: [(name: String, color: RGBAColor)] = [
        ("黒", .black), ("白", .white), ("グレー", .gray), ("赤", .red),
        ("オレンジ", .orange), ("黄", .yellow), ("緑", .green), ("青", .blue),
    ]
}

public struct TextAnnotation: Equatable, Sendable {
    /// 背景の箱の左上（画像のピクセル座標・左上原点）
    public var origin: CGPoint
    public var text: String
    /// フォントサイズ（ピクセル）
    public var fontSize: CGFloat
    public var color: RGBAColor
    public var hasBackground: Bool

    public init(origin: CGPoint, text: String, fontSize: CGFloat, color: RGBAColor, hasBackground: Bool) {
        self.origin = origin
        self.text = text
        self.fontSize = fontSize
        self.color = color
        self.hasBackground = hasBackground
    }

    /// 文字の周りの余白
    public var padding: CGFloat { (fontSize * 0.25).rounded() }
}

/// 編集レイヤーの中身。座標はすべて画像のピクセル座標（左上原点）。
public enum LayerContent: Equatable, Sendable {
    /// 不透明の塗りつぶし（ピクセル化・ぼかしは用意しない）
    case mask(rect: CGRect, color: RGBAColor)
    case text(TextAnnotation)
    case arrow(start: CGPoint, end: CGPoint, color: RGBAColor, lineWidth: CGFloat)
    case badge(center: CGPoint, number: Int, radius: CGFloat, color: RGBAColor)
    /// 枠（四角の線）。線は rect の内側に描く
    case frame(rect: CGRect, color: RGBAColor, lineWidth: CGFloat)
    /// 自動検出のマスク候補（確定時に、採用中のものだけ不透明で焼き込む）
    case candidate(MaskCandidate)
}

public struct EditorLayer: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var content: LayerContent

    public init(id: UUID = UUID(), content: LayerContent) {
        self.id = id
        self.content = content
    }

    public var isMask: Bool {
        if case .mask = content { return true }
        return false
    }

    public var candidate: MaskCandidate? {
        if case .candidate(let c) = content { return c }
        return nil
    }

    /// 矩形で表すレイヤー（マスク・候補・枠）の矩形
    public var rect: CGRect? {
        switch content {
        case .mask(let r, _): return r
        case .candidate(let c): return c.rect
        case .frame(let r, _, _): return r
        default: return nil
        }
    }

    /// 矩形を変える（マスク・候補・枠のみ）。候補は人が触ったので確認済みにする
    public func withRect(_ rect: CGRect) -> EditorLayer {
        var copy = self
        switch content {
        case .mask(_, let c): copy.content = .mask(rect: rect, color: c)
        case .frame(_, let c, let w): copy.content = .frame(rect: rect, color: c, lineWidth: w)
        case .candidate(var c): c.rect = rect; c.isReviewed = true; copy.content = .candidate(c)
        default: break
        }
        return copy
    }

    /// 候補の採用／除外を切り替える
    public func toggledCandidate() -> EditorLayer {
        guard case .candidate(var c) = content else { return self }
        c.isAdopted.toggle()
        c.isReviewed = true
        return EditorLayer(id: id, content: .candidate(c))
    }

    public func withCandidateAdopted(_ adopted: Bool) -> EditorLayer {
        guard case .candidate(var c) = content else { return self }
        c.isAdopted = adopted
        c.isReviewed = true
        return EditorLayer(id: id, content: .candidate(c))
    }

    public var color: RGBAColor {
        switch content {
        case .mask(_, let c): return c
        case .text(let t): return t.color
        case .arrow(_, _, let c, _): return c
        case .badge(_, _, _, let c): return c
        case .candidate(let c): return c.color
        case .frame(_, let c, _): return c
        }
    }

    public func withColor(_ color: RGBAColor) -> EditorLayer {
        var copy = self
        switch content {
        case .mask(let r, _): copy.content = .mask(rect: r, color: color.opaque)
        case .text(var t): t.color = color; copy.content = .text(t)
        case .arrow(let s, let e, _, let w): copy.content = .arrow(start: s, end: e, color: color, lineWidth: w)
        case .badge(let c, let n, let r, _): copy.content = .badge(center: c, number: n, radius: r, color: color)
        case .candidate(var c): c.color = color.opaque; copy.content = .candidate(c)
        case .frame(let r, _, let w): copy.content = .frame(rect: r, color: color, lineWidth: w)
        }
        return copy
    }

    /// 線の太さを変える（矢印・枠のみ）
    public func withLineWidth(_ width: CGFloat) -> EditorLayer {
        switch content {
        case .arrow(let s, let e, let c, _):
            return EditorLayer(id: id, content: .arrow(start: s, end: e, color: c, lineWidth: width))
        case .frame(let r, let c, _):
            return EditorLayer(id: id, content: .frame(rect: r, color: c, lineWidth: width))
        default:
            return self
        }
    }

    /// 線の太さ（矢印・枠のみ）
    public var lineWidth: CGFloat? {
        switch content {
        case .arrow(_, _, _, let w), .frame(_, _, let w): return w
        default: return nil
        }
    }

    /// 番号付き丸印の番号を変える（それ以外のレイヤーはそのまま）
    public func withBadgeNumber(_ number: Int) -> EditorLayer {
        guard case .badge(let c, _, let r, let color) = content else { return self }
        return EditorLayer(id: id, content: .badge(center: c, number: max(1, number), radius: r, color: color))
    }

    public func translated(by d: CGVector) -> EditorLayer {
        var copy = self
        switch content {
        case .mask(let r, let c):
            copy.content = .mask(rect: r.offsetBy(dx: d.dx, dy: d.dy), color: c)
        case .text(var t):
            t.origin = t.origin.offsetBy(d)
            copy.content = .text(t)
        case .arrow(let s, let e, let c, let w):
            copy.content = .arrow(start: s.offsetBy(d), end: e.offsetBy(d), color: c, lineWidth: w)
        case .badge(let center, let n, let r, let c):
            copy.content = .badge(center: center.offsetBy(d), number: n, radius: r, color: c)
        case .candidate(var c):
            c.rect = c.rect.offsetBy(dx: d.dx, dy: d.dy)
            copy.content = .candidate(c)
        case .frame(let r, let c, let w):
            copy.content = .frame(rect: r.offsetBy(dx: d.dx, dy: d.dy), color: c, lineWidth: w)
        }
        return copy
    }
}

extension CGPoint {
    public func offsetBy(_ d: CGVector) -> CGPoint { CGPoint(x: x + d.dx, y: y + d.dy) }
}
