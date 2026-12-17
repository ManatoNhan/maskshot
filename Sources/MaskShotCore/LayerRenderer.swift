import AppKit
import CoreGraphics

/// レイヤーの描画。画面表示と書き出しで同じ処理を使い、見た目と出力を一致させる。
public enum LayerRenderer {
    public enum Mode {
        /// 編集画面：候補は半透明で表示し、除外した候補は点線の枠だけ
        case screen
        /// 書き出し：採用中の候補を不透明の塗りつぶしにし、除外した候補は描かない
        case export
    }

    /// `ctx` は画像のピクセル座標・左上原点（y が下向き）になっていること。
    /// - Parameter scale: 画面表示の拡大率（候補の枠線の太さを画面上で一定にするため）
    /// - Parameter labels: 塗りつぶしに書く種類（「人名A」など）。MaskLabeler で作る
    public static func draw(_ layers: [EditorLayer], in ctx: CGContext, mode: Mode = .export, scale: CGFloat = 1,
                            labels: [UUID: String] = [:]) {
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        defer { NSGraphicsContext.current = previous }
        guard mode == .export, !labels.isEmpty else {
            for layer in layers { draw(layer, in: ctx, mode: mode, scale: scale, label: labels[layer.id]) }
            return
        }
        // 書き出し：塗りつぶしを先に全部描いてから種類を書く（隣の塗りで文字が隠れないように）
        for layer in layers { draw(layer, in: ctx, mode: mode, scale: scale) }
        for layer in layers {
            guard let label = labels[layer.id], let c = layer.candidate, c.isAdopted else { continue }
            ctx.saveGState()
            drawLabel(label, in: maskPixelRect(c.rect), fill: c.color, ctx: ctx)
            ctx.restoreGState()
        }
    }

    /// 書き出し用：ImageExporter の overlay（左下原点）に渡す描画処理
    public static func exportOverlay(layers: [EditorLayer], imageHeight: Int,
                                     labels: [UUID: String] = [:]) -> (CGContext) -> Void {
        { ctx in
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(imageHeight))
            ctx.scaleBy(x: 1, y: -1)
            draw(layers, in: ctx, mode: .export, labels: labels)
            ctx.restoreGState()
        }
    }

    public static func draw(_ layer: EditorLayer, in ctx: CGContext, mode: Mode = .export, scale: CGFloat = 1,
                            label: String? = nil) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        switch layer.content {
        case .candidate(let c):
            switch mode {
            case .export:
                guard c.isAdopted else { return }
                ctx.setShouldAntialias(false)
                ctx.setFillColor(c.color.opaque.cgColor)
                let rect = maskPixelRect(c.rect)
                ctx.fill(rect)
                if let label { drawLabel(label, in: rect, fill: c.color, ctx: ctx) }
            case .screen:
                drawCandidatePreview(c, in: ctx, scale: scale)
                if let label, c.isAdopted { drawLabelTag(label, for: maskPixelRect(c.rect), tint: candidateTint(c), scale: scale, ctx: ctx) }
            }

        case .frame(let rect, let color, let lineWidth):
            let w = min(lineWidth, rect.width / 2, rect.height / 2)
            guard w > 0 else { return }
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w)
            ctx.setLineJoin(.miter)
            ctx.stroke(rect.insetBy(dx: w / 2, dy: w / 2))

        case .mask(let rect, let color):
            // 画素の境目に合わせて外側へ広げ、アンチエイリアスなしで塗る（縁が半透明にならないように）
            ctx.setShouldAntialias(false)
            ctx.setFillColor(color.opaque.cgColor)
            ctx.fill(maskPixelRect(rect))

        case .text(let t):
            let box = textBounds(t)
            if t.hasBackground {
                let bg: RGBAColor = t.color.isLight ? .black : .white
                ctx.setFillColor(bg.cgColor)
                let radius = t.fontSize * 0.2
                ctx.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.fillPath()
            }
            let string = attributedText(t)
            string.draw(at: CGPoint(x: t.origin.x + t.padding, y: t.origin.y + t.padding))

        case .arrow(let start, let end, let color, let lineWidth):
            drawArrow(from: start, to: end, color: color, lineWidth: lineWidth, in: ctx)

        case .badge(let center, let number, let radius, let color):
            let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setStrokeColor(RGBAColor.white.cgColor)
            ctx.setLineWidth(max(1, radius * 0.12))
            ctx.strokeEllipse(in: circle.insetBy(dx: radius * 0.06, dy: radius * 0.06))
            let label = NSAttributedString(string: "\(number)", attributes: [
                .font: NSFont.systemFont(ofSize: radius * (number >= 10 ? 0.9 : 1.1), weight: .bold),
                .foregroundColor: color.isLight ? NSColor.black : NSColor.white,
            ])
            let size = label.size()
            label.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
        }
    }

    /// 塗りつぶしの中に種類を書く（書き出し用）。入りきらなければ書かない
    private static func drawLabel(_ label: String, in rect: CGRect, fill: RGBAColor, ctx: CGContext) {
        let minimum: CGFloat = 7
        var size = min(rect.height * 0.72, 48)
        guard size >= minimum else { return }
        func text(_ size: CGFloat) -> NSAttributedString {
            NSAttributedString(string: label, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: fill.isLight ? NSColor.black : NSColor.white,
            ])
        }
        var string = text(size)
        let available = rect.width - max(2, rect.height * 0.15)
        let width = string.size().width
        if width > available {
            size *= available / width
            guard size >= minimum else { return }
            string = text(size)
        }
        let measured = string.size()
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.setShouldAntialias(true)
        string.draw(at: CGPoint(x: rect.midX - measured.width / 2, y: rect.midY - measured.height / 2))
        ctx.restoreGState()
    }

    /// 編集画面：候補の左上に小さな札で種類を出す（元の文字と重ならないように）
    private static func drawLabelTag(_ label: String, for rect: CGRect, tint: RGBAColor, scale: CGFloat, ctx: CGContext) {
        let s = 1 / max(scale, 0.01)
        let string = NSAttributedString(string: label, attributes: [
            .font: NSFont.systemFont(ofSize: 9 * s, weight: .semibold), .foregroundColor: NSColor.white,
        ])
        let size = string.size()
        let tag = CGRect(x: rect.minX, y: rect.minY - size.height - 2 * s, width: size.width + 6 * s, height: size.height + 2 * s)
        ctx.setFillColor(tint.cgColor)
        ctx.fill(tag)
        string.draw(at: CGPoint(x: tag.minX + 3 * s, y: tag.minY + 1 * s))
    }

    /// 候補の色：通常は赤系、確信度が低いものはオレンジ系で見分ける
    public static func candidateTint(_ c: MaskCandidate) -> RGBAColor {
        c.confidence == .low ? RGBAColor(red: 1.0, green: 0.55, blue: 0.0) : RGBAColor(red: 0.92, green: 0.16, blue: 0.24)
    }

    private static func drawCandidatePreview(_ c: MaskCandidate, in ctx: CGContext, scale: CGFloat) {
        let tint = candidateTint(c)
        let rect = maskPixelRect(c.rect)
        let line = 1.5 / max(scale, 0.01)
        if c.isAdopted {
            // 半透明の塗り＋枠線（元の文字が透けて見える）
            ctx.setFillColor(RGBAColor(red: tint.red, green: tint.green, blue: tint.blue, alpha: 0.35).cgColor)
            ctx.fill(rect)
            ctx.setStrokeColor(tint.cgColor)
            ctx.setLineWidth(line)
            if c.confidence == .low { ctx.setLineDash(phase: 0, lengths: [6 * line, 3 * line]) }
            ctx.stroke(rect.insetBy(dx: line / 2, dy: line / 2))
        } else {
            // 除外：点線の枠だけ
            ctx.setStrokeColor(RGBAColor.gray.cgColor)
            ctx.setLineWidth(line)
            ctx.setLineDash(phase: 0, lengths: [2 * line, 2 * line])
            ctx.stroke(rect.insetBy(dx: line / 2, dy: line / 2))
        }
    }

    /// マスクが実際に塗る画素の範囲
    public static func maskPixelRect(_ rect: CGRect) -> CGRect {
        CGRect(x: floor(rect.minX), y: floor(rect.minY),
               width: ceil(rect.maxX) - floor(rect.minX), height: ceil(rect.maxY) - floor(rect.minY))
    }

    public static func attributedText(_ t: TextAnnotation) -> NSAttributedString {
        NSAttributedString(string: t.text.isEmpty ? " " : t.text, attributes: [
            .font: NSFont.systemFont(ofSize: t.fontSize, weight: .semibold),
            .foregroundColor: NSColor(cgColor: t.color.cgColor) ?? .black,
        ])
    }

    public static func textBounds(_ t: TextAnnotation) -> CGRect {
        let size = attributedText(t).size()
        return CGRect(x: t.origin.x, y: t.origin.y,
                      width: ceil(size.width) + t.padding * 2, height: ceil(size.height) + t.padding * 2)
    }

    static func arrowHead(lineWidth: CGFloat, length: CGFloat) -> (length: CGFloat, width: CGFloat) {
        let head = min(max(lineWidth * 3.5, 8), length)
        return (head, head * 0.9)
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, color: RGBAColor,
                                  lineWidth: CGFloat, in ctx: CGContext) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return }
        let ux = dx / length, uy = dy / length
        let head = arrowHead(lineWidth: lineWidth, length: length)
        let base = CGPoint(x: end.x - ux * head.length * 0.85, y: end.y - uy * head.length * 0.85)
        let headBase = CGPoint(x: end.x - ux * head.length, y: end.y - uy * head.length)
        let px = -uy * head.width / 2, py = ux * head.width / 2

        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.move(to: start)
        ctx.addLine(to: base)
        ctx.strokePath()

        ctx.setFillColor(color.cgColor)
        ctx.move(to: end)
        ctx.addLine(to: CGPoint(x: headBase.x + px, y: headBase.y + py))
        ctx.addLine(to: CGPoint(x: headBase.x - px, y: headBase.y - py))
        ctx.closePath()
        ctx.fillPath()
    }

    /// レイヤーが描く範囲（選択枠・当たり判定・トリミングで使う）
    public static func bounds(of layer: EditorLayer) -> CGRect {
        switch layer.content {
        case .mask(let r, _):
            return r
        case .candidate(let c):
            return c.rect
        case .text(let t):
            return textBounds(t)
        case .arrow(let s, let e, _, let w):
            let head = arrowHead(lineWidth: w, length: hypot(e.x - s.x, e.y - s.y))
            let pad = max(w, head.width) / 2
            return EditorGeometry.rect(from: s, to: e).insetBy(dx: -pad, dy: -pad)
        case .badge(let c, _, let r, _):
            return CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        case .frame(let r, _, _):
            return r
        }
    }

    /// 一番上にあるレイヤーから順に当たり判定する
    public static func hitTest(_ layers: [EditorLayer], at p: CGPoint, tolerance: CGFloat) -> EditorLayer? {
        for layer in layers.reversed() {
            switch layer.content {
            case .mask(let r, _):
                if r.insetBy(dx: -tolerance, dy: -tolerance).contains(p) { return layer }
            case .candidate(let c):
                if c.rect.insetBy(dx: -tolerance, dy: -tolerance).contains(p) { return layer }
            case .text(let t):
                if textBounds(t).insetBy(dx: -tolerance, dy: -tolerance).contains(p) { return layer }
            case .arrow(let s, let e, _, let w):
                if EditorGeometry.distance(from: p, toSegment: s, e) <= max(w / 2, 1) + tolerance { return layer }
            case .badge(let c, _, let r, _):
                if hypot(p.x - c.x, p.y - c.y) <= r + tolerance { return layer }
            case .frame(let r, _, let w):
                // 線の上だけで当てる（枠の中の候補などを選べるように）
                let outer = r.insetBy(dx: -tolerance, dy: -tolerance)
                let inner = r.insetBy(dx: w + tolerance, dy: w + tolerance)
                if outer.contains(p) && (inner.isNull || inner.width <= 0 || inner.height <= 0 || !inner.contains(p)) {
                    return layer
                }
            }
        }
        return nil
    }
}
