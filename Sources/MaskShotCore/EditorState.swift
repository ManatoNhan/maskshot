import CoreGraphics
import Foundation

/// 編集中の状態（元画像とレイヤー）。Undo はこの状態を丸ごと記録する。
public struct EditorState {
    public var image: CGImage
    public var layers: [EditorLayer]
    /// 撮影した画像から見た、いまの画像の左上の位置（トリミングで動く）
    public var cropOrigin: CGPoint = .zero
    /// 非同期に届いた候補のうち、この状態に入っている束の数（Undo で戻っても補うために使う）
    public var appliedCandidateBatches = 0

    public init(image: CGImage, layers: [EditorLayer] = []) {
        self.image = image
        self.layers = layers
    }

    /// 撮影した画像の座標で作った候補を、いまの画像の座標に直して加える。
    /// 候補は手で描いたマスクや注釈より下に置く。
    public mutating func insertCandidates(_ batch: [EditorLayer]) {
        let offset = CGVector(dx: -cropOrigin.x, dy: -cropOrigin.y)
        let bounds = imageBounds
        var mapped: [EditorLayer] = []
        for layer in batch where self.layer(layer.id) == nil {
            guard let rect = layer.rect else { continue }
            let r = rect.offsetBy(dx: offset.dx, dy: offset.dy).intersection(bounds)
            guard !r.isNull, r.width > 0, r.height > 0 else { continue }
            var moved = layer.translated(by: offset)
            if case .candidate(var c) = moved.content {
                c.rect = r
                moved.content = .candidate(c)
            }
            mapped.append(moved)
        }
        let insertAt = layers.firstIndex { $0.candidate == nil } ?? layers.count
        layers.insert(contentsOf: mapped, at: insertAt)
    }

    public var candidateSummary: CandidateSummary {
        var s = CandidateSummary(adopted: 0, excluded: 0, unreviewedLow: 0)
        for c in layers.compactMap(\.candidate) {
            if c.isAdopted { s.adopted += 1 } else { s.excluded += 1 }
            if c.confidence == .low && !c.isReviewed { s.unreviewedLow += 1 }
        }
        return s
    }

    public var imageSize: CGSize { CGSize(width: image.width, height: image.height) }
    public var imageBounds: CGRect { CGRect(origin: .zero, size: imageSize) }

    /// 次に置く番号付き丸印の番号（同じ色の丸印の最大番号 + 1）。
    /// 色ごとに別の連番にできる（例：赤で 1〜3、黄色でまた 1 から）
    public func nextBadgeNumber(for color: RGBAColor) -> Int {
        let numbers = layers.compactMap { layer -> Int? in
            if case .badge(_, let n, _, let c) = layer.content, c == color { return n }
            return nil
        }
        return (numbers.max() ?? 0) + 1
    }

    public func index(of id: UUID) -> Int? { layers.firstIndex { $0.id == id } }
    public func layer(_ id: UUID) -> EditorLayer? { layers.first { $0.id == id } }

    public mutating func replace(_ layer: EditorLayer) {
        if let i = index(of: layer.id) { layers[i] = layer }
    }

    public mutating func remove(_ id: UUID) {
        layers.removeAll { $0.id == id }
    }

    /// 同じ状態か（画像は同一インスタンスかで比べる）
    public func isSame(as other: EditorState) -> Bool {
        image === other.image && layers == other.layers && cropOrigin == other.cropOrigin
            && appliedCandidateBatches == other.appliedCandidateBatches
    }

    /// 切り抜く。範囲の外にあるレイヤーは破棄し、マスクは範囲内に収まるよう切り詰める。
    /// - Parameter rect: 画像のピクセル座標（左上原点）
    public func cropped(to rect: CGRect) -> EditorState? {
        let crop = rect.integral.intersection(imageBounds)
        guard !crop.isNull, crop.width >= 1, crop.height >= 1,
              let newImage = image.cropping(to: crop) else { return nil }
        let offset = CGVector(dx: -crop.minX, dy: -crop.minY)
        var newLayers: [EditorLayer] = []
        for layer in layers {
            switch layer.content {
            case .mask, .candidate:
                let clipped = layer.rect!.intersection(crop)
                guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { continue }
                var kept = layer
                switch layer.content {
                case .mask(_, let c): kept.content = .mask(rect: clipped, color: c)
                case .candidate(var c): c.rect = clipped; kept.content = .candidate(c)
                default: break
                }
                newLayers.append(kept.translated(by: offset))
            default:
                guard LayerRenderer.bounds(of: layer).intersects(crop) else { continue }
                newLayers.append(layer.translated(by: offset))
            }
        }
        var result = EditorState(image: newImage, layers: newLayers)
        result.cropOrigin = CGPoint(x: cropOrigin.x + crop.minX, y: cropOrigin.y + crop.minY)
        result.appliedCandidateBatches = appliedCandidateBatches
        return result
    }
}
