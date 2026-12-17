import AppKit
import Carbon.HIToolbox
import MaskShotCore

protocol EditorCanvasDelegate: AnyObject {
    func canvasRequestsConfirm(_ canvas: EditorCanvasView)
    func canvasRequestsDiscard(_ canvas: EditorCanvasView)
    /// 右クリックから辞書に登録する（always：常に隠す／false：今後は隠さない）
    func canvas(_ canvas: EditorCanvasView, register text: String, category: CandidateCategory, always: Bool)
    func canvasStateDidChange(_ canvas: EditorCanvasView)
}

/// 画像とレイヤーを描き、マウスとキーで編集するビュー。
/// 座標は「ビュー座標（ポイント・左上原点）」と「画像座標（ピクセル・左上原点）」を行き来する。
final class EditorCanvasView: NSView, NSTextFieldDelegate {
    let model: EditorModel
    weak var delegate: EditorCanvasDelegate?
    var style: EditorStyle
    let pixelsPerPoint: CGFloat

    var tool: EditorTool = .select {
        didSet {
            guard tool != oldValue else { return }
            commitTextEditing()
            cancelDrag()
            if oldValue == .crop { cropRect = nil }
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
            notify()
        }
    }

    private(set) var selectedID: UUID? {
        didSet {
            if selectedID != oldValue {
                needsDisplay = true
                notify()
            }
        }
    }

    /// 切り抜き範囲（確定前）
    private(set) var cropRect: CGRect? {
        didSet { needsDisplay = true; notify() }
    }

    private enum Drag {
        case none
        case creatingMask(start: CGPoint)
        case creatingArrow(start: CGPoint)
        case creatingFrame(start: CGPoint)
        case creatingCrop(start: CGPoint)
        case moving(id: UUID, start: CGPoint, original: EditorLayer)
        case resizingRect(id: UUID, handle: EditorGeometry.Handle, original: EditorLayer, rect: CGRect)
        case movingArrowEnd(id: UUID, isStart: Bool)
    }

    private var drag: Drag = .none
    /// マウスを押してから実際に動かしたか（クリックとドラッグの区別）
    private var dragMoved = false
    /// 作成中（マウスを離す前）のレイヤー
    private var draftLayer: EditorLayer?

    // テキスト入力
    private var textField: NSTextField?
    private var editingTextID: UUID?
    private var editingAnnotation: TextAnnotation?

    /// 塗りつぶしに「人名A」のように種類を書く（設定）
    var showsLabels = false { didSet { if showsLabels != oldValue { needsDisplay = true } } }

    private let padding: CGFloat = 16
    private let handleSize: CGFloat = 8

    init(model: EditorModel, pixelsPerPoint: CGFloat) {
        self.model = model
        self.pixelsPerPoint = pixelsPerPoint
        self.style = EditorStyle(pixelsPerPoint: pixelsPerPoint)
        super.init(frame: .zero)
        clipsToBounds = true // 拡大した画像を上下のバーや一覧の上に描かない
        NotificationCenter.default.addObserver(
            self, selector: #selector(undoWillChange),
            name: .NSUndoManagerWillUndoChange, object: model.undoManager)
        NotificationCenter.default.addObserver(
            self, selector: #selector(undoWillChange),
            name: .NSUndoManagerWillRedoChange, object: model.undoManager)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var selectedLayer: EditorLayer? { selectedID.flatMap { model.state.layer($0) } }
    var isEditingText: Bool { textField != nil }

    /// モデルが変わったとき（Undo を含む）に呼ぶ
    func modelDidChange() {
        if let id = selectedID, model.state.layer(id) == nil { selectedID = nil }
        // 切り抜き（と、その取り消し）で画像の大きさが変わったら全体表示に戻す
        if model.state.imageSize != zoomedImageSize {
            zoomedImageSize = model.state.imageSize
            zoom = 1
            pan = .zero
        }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    private func notify() { delegate?.canvasStateDidChange(self) }

    // MARK: - 座標変換

    /// 全体表示に対する倍率（1 = 全体表示）
    private var zoom: CGFloat = 1
    /// 拡大中の表示位置（中央からのずれ、ビュー pt）
    private var pan: CGPoint = .zero
    private lazy var zoomedImageSize: CGSize = model.state.imageSize

    /// 全体表示のときの scale。ウィンドウの大きさに合わせて、縦横比を保ったまま拡大・縮小する
    private var fitScale: CGFloat {
        let size = model.state.imageSize
        guard size.width > 0, size.height > 0 else { return 1 }
        let available = CGSize(width: max(1, bounds.width - padding * 2), height: max(1, bounds.height - padding * 2))
        return min(available.width / size.width, available.height / size.height, 8 / pixelsPerPoint)
    }

    /// 最大の倍率（実寸の 8 倍まで）
    private var maxZoom: CGFloat { max(1, 8 / pixelsPerPoint / max(fitScale, 0.0001)) }

    /// ビュー pt / 画像 px
    var scale: CGFloat { fitScale * min(zoom, maxZoom) }

    /// 実寸（撮影時の画面上の大きさ）を 100 とした表示倍率
    var zoomPercent: Int { Int((scale * pixelsPerPoint * 100).rounded()) }
    var canZoomIn: Bool { zoom < maxZoom * 0.999 }
    var canZoomOut: Bool { zoom > 1.001 }

    /// ビュー上で画像を描く範囲
    var imageRect: CGRect {
        let size = model.state.imageSize
        guard size.width > 0, size.height > 0 else { return .zero }
        let w = size.width * scale, h = size.height * scale
        let offset = clampedPan(pan, width: w, height: h)
        return CGRect(x: ((bounds.width - w) / 2 + offset.x).rounded(),
                      y: ((bounds.height - h) / 2 + offset.y).rounded(), width: w, height: h)
    }

    /// 画像の端が余白より内側に入らない範囲に収める
    private func clampedPan(_ p: CGPoint, width: CGFloat, height: CGFloat) -> CGPoint {
        let mx = max(0, (width - (bounds.width - padding * 2)) / 2)
        let my = max(0, (height - (bounds.height - padding * 2)) / 2)
        return CGPoint(x: min(max(p.x, -mx), mx), y: min(max(p.y, -my), my))
    }

    /// 倍率を変える。anchor（ビュー座標）の下にある画像の位置は動かさない
    private func setZoom(_ value: CGFloat, anchor: CGPoint? = nil) {
        let anchor = anchor ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let p = toImage(anchor)
        zoom = min(max(value, 1), maxZoom)
        let size = model.state.imageSize
        let w = size.width * scale, h = size.height * scale
        pan = clampedPan(CGPoint(x: anchor.x - p.x * scale - (bounds.width - w) / 2,
                                 y: anchor.y - p.y * scale - (bounds.height - h) / 2), width: w, height: h)
        viewportChanged()
    }

    private func viewportChanged() {
        updateTextFieldAppearance()
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        notify()
    }

    func zoomIn() { setZoom(zoom * 1.25) }
    func zoomOut() { setZoom(zoom / 1.25) }
    func zoomToFit() { setZoom(1) }

    /// 幅に合わせ（実寸まで）、先頭を表示する
    func zoomToWidth() {
        let wanted = min((bounds.width - padding * 2) / max(1, model.state.imageSize.width), 1 / pixelsPerPoint)
        zoom = min(max(1, wanted / max(fitScale, 0.0001)), maxZoom)
        pan = CGPoint(x: 0, y: CGFloat.greatestFiniteMagnitude) // 表示するときに端で止まる
        let r = imageRect
        pan = clampedPan(pan, width: r.width, height: r.height)
        viewportChanged()
    }

    override func magnify(with event: NSEvent) {
        setZoom(zoom * (1 + event.magnification), anchor: convert(event.locationInWindow, from: nil))
    }

    /// スクロールで表示位置を移動、⌘＋スクロールで拡大・縮小
    override func scrollWheel(with event: NSEvent) {
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
        if event.modifierFlags.contains(.command) {
            setZoom(zoom * exp(event.scrollingDeltaY * unit * 0.005), anchor: convert(event.locationInWindow, from: nil))
            return
        }
        let r = imageRect
        pan = clampedPan(CGPoint(x: pan.x + event.scrollingDeltaX * unit, y: pan.y + event.scrollingDeltaY * unit),
                         width: r.width, height: r.height)
        viewportChanged()
    }

    func toImage(_ p: CGPoint) -> CGPoint {
        let r = imageRect
        return CGPoint(x: (p.x - r.minX) / scale, y: (p.y - r.minY) / scale)
    }

    func toView(_ p: CGPoint) -> CGPoint {
        let r = imageRect
        return CGPoint(x: r.minX + p.x * scale, y: r.minY + p.y * scale)
    }

    func toView(_ rect: CGRect) -> CGRect {
        let o = toView(rect.origin)
        return CGRect(x: o.x, y: o.y, width: rect.width * scale, height: rect.height * scale)
    }

    private func clampedImagePoint(_ event: NSEvent) -> CGPoint {
        EditorGeometry.clamp(toImage(convert(event.locationInWindow, from: nil)), to: model.state.imageSize)
    }

    /// 当たり判定の余裕（画面上で 4pt）
    private var tolerance: CGFloat { 4 / scale }

    // MARK: - 描画

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()

        let r = imageRect
        let state = model.state

        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: scale, y: scale)
        ctx.clip(to: CGRect(origin: .zero, size: state.imageSize))
        // ビューは左上原点なので、画像は上下を反転して描く
        ctx.saveGState()
        ctx.translateBy(x: 0, y: state.imageSize.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(state.image, in: CGRect(origin: .zero, size: state.imageSize))
        ctx.restoreGState()

        var layers = state.layers
        if let editing = editingTextID { layers.removeAll { $0.id == editing } }
        if let draft = draftLayer { layers.append(draft) }
        let labels = showsLabels ? MaskLabeler.labels(for: state.layers) : [:]
        LayerRenderer.draw(layers, in: ctx, mode: .screen, scale: scale, labels: labels)
        ctx.restoreGState()

        drawSelection()
        drawCropOverlay()
    }

    private func drawSelection() {
        guard let layer = selectedLayer, editingTextID != layer.id else { return }
        let frame = toView(LayerRenderer.bounds(of: layer)).insetBy(dx: -2, dy: -2)
        let path = NSBezierPath(rect: frame)
        path.lineWidth = 1
        NSColor.white.setStroke()
        path.stroke()
        path.setLineDash([4, 3], count: 2, phase: 0)
        NSColor.controlAccentColor.setStroke()
        path.stroke()

        for point in handlePoints(for: layer).map(\.point) {
            let h = CGRect(x: point.x - handleSize / 2, y: point.y - handleSize / 2, width: handleSize, height: handleSize)
            NSColor.white.setFill()
            NSBezierPath(ovalIn: h).fill()
            NSColor.controlAccentColor.setStroke()
            NSBezierPath(ovalIn: h).stroke()
        }
    }

    private func drawCropOverlay() {
        guard tool == .crop else { return }
        let r = imageRect
        guard let crop = cropRect else { return }
        let c = toView(crop)
        let dim = NSBezierPath(rect: r)
        dim.append(NSBezierPath(rect: c).reversed)
        NSColor.black.withAlphaComponent(0.5).setFill()
        dim.fill()
        NSColor.white.setStroke()
        let border = NSBezierPath(rect: c)
        border.lineWidth = 1.5
        border.stroke()

        let label = "\(Int(crop.width.rounded()))×\(Int(crop.height.rounded())) px　Enter で切り抜き／Esc で取り消し"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white,
        ]
        let size = (label as NSString).size(withAttributes: attrs)
        var origin = CGPoint(x: c.minX, y: c.maxY + 4)
        if origin.y + size.height + 4 > bounds.maxY { origin.y = c.maxY - size.height - 8 }
        let bg = CGRect(x: origin.x, y: origin.y, width: size.width + 8, height: size.height + 4)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: bg, xRadius: 3, yRadius: 3).fill()
        (label as NSString).draw(at: CGPoint(x: origin.x + 4, y: origin.y + 2), withAttributes: attrs)
    }

    // MARK: - つまみ

    private enum HandleKind {
        case rect(EditorGeometry.Handle)
        case arrowStart
        case arrowEnd
    }

    private func handlePoints(for layer: EditorLayer) -> [(kind: HandleKind, point: CGPoint)] {
        if let rect = layer.rect {
            return EditorGeometry.Handle.allCases.map { (.rect($0), toView($0.position(in: rect))) }
        }
        switch layer.content {
        case .arrow(let s, let e, _, _):
            return [(.arrowStart, toView(s)), (.arrowEnd, toView(e))]
        default:
            return []
        }
    }

    private func handleHit(at viewPoint: CGPoint) -> HandleKind? {
        guard let layer = selectedLayer else { return nil }
        for (kind, p) in handlePoints(for: layer) where hypot(p.x - viewPoint.x, p.y - viewPoint.y) <= handleSize {
            return kind
        }
        return nil
    }

    override func resetCursorRects() {
        addCursorRect(imageRect.intersection(bounds), cursor: tool.cursor)
    }

    // MARK: - マウス

    override func mouseDown(with event: NSEvent) {
        if isEditingText {
            commitTextEditing()
            return
        }
        window?.makeFirstResponder(self)
        dragMoved = false
        let viewPoint = convert(event.locationInWindow, from: nil)
        let p = clampedImagePoint(event)
        let state = model.state

        // 選択中レイヤーのつまみ（トリミング以外のツールで有効）
        if tool != .crop, let id = selectedID, let kind = handleHit(at: viewPoint), let layer = selectedLayer {
            model.beginInteractive()
            switch (kind, layer.content) {
            case (.rect(let handle), _) where layer.rect != nil:
                drag = .resizingRect(id: id, handle: handle, original: layer, rect: layer.rect!)
            case (.arrowStart, _):
                drag = .movingArrowEnd(id: id, isStart: true)
            case (.arrowEnd, _):
                drag = .movingArrowEnd(id: id, isStart: false)
            default:
                model.cancelInteractive()
            }
            return
        }

        switch tool {
        case .select:
            let raw = toImage(viewPoint)
            if let hit = LayerRenderer.hitTest(state.layers, at: raw, tolerance: tolerance) {
                selectedID = hit.id
                if event.clickCount == 2, case .text(let t) = hit.content {
                    beginTextEditing(t, existingID: hit.id)
                    return
                }
                model.beginInteractive()
                drag = .moving(id: hit.id, start: raw, original: hit)
            } else {
                selectedID = nil
            }

        case .mask:
            selectedID = nil
            drag = .creatingMask(start: p)

        case .arrow:
            selectedID = nil
            drag = .creatingArrow(start: p)

        case .frame:
            selectedID = nil
            drag = .creatingFrame(start: p)

        case .text:
            let raw = toImage(viewPoint)
            if let hit = LayerRenderer.hitTest(state.layers, at: raw, tolerance: tolerance),
               case .text(let t) = hit.content {
                selectedID = hit.id
                beginTextEditing(t, existingID: hit.id)
            } else {
                selectedID = nil
                let t = TextAnnotation(origin: p, text: "", fontSize: style.fontSize,
                                       color: style.annotationColor, hasBackground: style.textBackground)
                beginTextEditing(t, existingID: nil)
            }

        case .badge:
            let number = nextBadgeNumber
            let layer = EditorLayer(content: .badge(
                center: p, number: number, radius: style.badgeRadius, color: style.annotationColor))
            model.perform("番号付き丸印") { $0.layers.append(layer) }
            // 手動で指定した番号からは、続きの番号を振る
            if style.badgeNumberOverride != nil { style.badgeNumberOverride = number + 1 }
            selectedID = layer.id

        case .crop:
            drag = .creatingCrop(start: p)
        }
    }

    /// 右クリック：候補の文字列、または手で置いたマスクの下の文字を辞書に登録する
    override func menu(for event: NSEvent) -> NSMenu? {
        guard !isEditingText, !isDragging, tool != .crop else { return nil }
        let p = toImage(convert(event.locationInWindow, from: nil))
        guard let hit = LayerRenderer.hitTest(model.state.layers, at: p, tolerance: tolerance) else { return nil }
        let text: String
        var category = CandidateCategory.custom
        if let c = hit.candidate {
            text = c.text
            category = c.category
        } else if hit.isMask, let rect = hit.rect {
            text = TextSnapper.text(in: rect, lines: model.currentOCRLines)
        } else {
            return nil
        }
        guard !text.isEmpty else { return nil }
        selectedID = hit.id
        let short = text.count > 24 ? text.prefix(24) + "…" : text[...]
        let menu = NSMenu()
        for (title, always) in [("「\(short)」を常に隠す", true), ("「\(short)」を今後は隠さない", false)] {
            let item = NSMenuItem(title: title, action: #selector(registerFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = Registration(text: text, category: category, always: always)
            menu.addItem(item)
        }
        return menu
    }

    private struct Registration {
        let text: String
        let category: CandidateCategory
        let always: Bool
    }

    @objc private func registerFromMenu(_ sender: NSMenuItem) {
        guard let r = sender.representedObject as? Registration else { return }
        delegate?.canvas(self, register: r.text, category: r.category, always: r.always)
    }

    override func mouseDragged(with event: NSEvent) {
        let p = clampedImagePoint(event)
        dragMoved = true
        switch drag {
        case .none:
            return
        case .creatingMask(let start):
            var rect = EditorGeometry.rect(from: start, to: p)
            // 文字の上をドラッグしたら OCR の文字単位に合わせる（Shift で合わせない）
            if !event.modifierFlags.contains(.shift),
               let snapped = TextSnapper.snap(rect, lines: model.currentOCRLines) {
                rect = snapped.intersection(model.state.imageBounds)
            }
            draftLayer = EditorLayer(content: .mask(rect: rect, color: style.maskColor))
        case .creatingArrow(let start):
            let end = event.modifierFlags.contains(.shift) ? EditorGeometry.snap45(from: start, to: p) : p
            draftLayer = EditorLayer(content: .arrow(start: start, end: end, color: style.annotationColor,
                                                     lineWidth: style.lineWidth))
        case .creatingFrame(let start):
            draftLayer = EditorLayer(content: .frame(rect: EditorGeometry.rect(from: start, to: p),
                                                     color: style.annotationColor, lineWidth: style.lineWidth))
        case .creatingCrop(let start):
            cropRect = EditorGeometry.rect(from: start, to: p)
        case .moving(let id, let start, let original):
            let raw = toImage(convert(event.locationInWindow, from: nil))
            var d = CGVector(dx: raw.x - start.x, dy: raw.y - start.y)
            if event.modifierFlags.contains(.shift) { // Shift で水平・垂直に固定
                if abs(d.dx) > abs(d.dy) { d.dy = 0 } else { d.dx = 0 }
            }
            var moved = original.translated(by: d)
            if moved.candidate != nil, let r = moved.rect { moved = moved.withRect(r) } // 動かした候補は確認済み
            model.updateInteractive { $0.replace(moved) }
            _ = id
        case .resizingRect(_, let handle, let original, let rect):
            let resized = EditorGeometry.resize(rect, handle: handle, to: p)
            model.updateInteractive { $0.replace(original.withRect(resized)) }
        case .movingArrowEnd(let id, let isStart):
            guard let layer = model.state.layer(id), case .arrow(let s, let e, let c, let w) = layer.content else { return }
            let shift = event.modifierFlags.contains(.shift)
            let updated: LayerContent = isStart
                ? .arrow(start: shift ? EditorGeometry.snap45(from: e, to: p) : p, end: e, color: c, lineWidth: w)
                : .arrow(start: s, end: shift ? EditorGeometry.snap45(from: s, to: p) : p, color: c, lineWidth: w)
            model.updateInteractive { $0.replace(EditorLayer(id: id, content: updated)) }
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let current = drag
        drag = .none
        let minSize = 3 / scale // 画面上で 3pt 未満は誤操作とみなす
        switch current {
        case .none:
            break
        case .creatingMask(let start):
            if let draft = draftLayer, case .mask(let rect, _) = draft.content,
               rect.width >= minSize, rect.height >= minSize {
                model.perform("マスク") { $0.layers.append(draft) }
                selectedID = draft.id
            } else if let hit = LayerRenderer.hitTest(model.state.layers, at: start, tolerance: 0), hit.candidate != nil {
                // マスクツールでも、候補をクリックしたら採用／除外を切り替える
                toggleCandidate(hit.id)
            }
        case .creatingArrow:
            if let draft = draftLayer, case .arrow(let s, let e, _, _) = draft.content,
               hypot(e.x - s.x, e.y - s.y) >= minSize * 3 {
                model.perform("矢印") { $0.layers.append(draft) }
                selectedID = draft.id
            }
        case .creatingFrame:
            if let draft = draftLayer, case .frame(let rect, _, _) = draft.content,
               rect.width >= minSize * 3, rect.height >= minSize * 3 {
                model.perform("枠") { $0.layers.append(draft) }
                selectedID = draft.id
            }
        case .creatingCrop:
            if let crop = cropRect, crop.width < minSize || crop.height < minSize { cropRect = nil }
        case .moving(let id, _, let original):
            if !dragMoved, original.candidate != nil {
                // 動かさずにクリックした候補は、採用／除外を切り替える
                model.cancelInteractive()
                toggleCandidate(id)
            } else {
                model.endInteractive("移動")
            }
        case .resizingRect, .movingArrowEnd:
            model.endInteractive("サイズ変更")
        }
        draftLayer = nil
        needsDisplay = true
    }

    private func cancelDrag() {
        switch drag {
        case .moving, .resizingRect, .movingArrowEnd: model.cancelInteractive()
        case .creatingCrop: cropRect = nil
        default: break
        }
        drag = .none
        draftLayer = nil
        needsDisplay = true
    }

    private var isDragging: Bool {
        if case .none = drag { return false }
        return true
    }

    // MARK: - キー

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control])
        guard mods.isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch Int(event.keyCode) {
        case kVK_Escape:
            // 優先順：ドラッグの取り消し → 切り抜き範囲の取り消し → 選択の解除 → 破棄
            if isDragging { cancelDrag() }
            else if cropRect != nil { cropRect = nil }
            else if selectedID != nil { selectedID = nil }
            else { delegate?.canvasRequestsDiscard(self) }
            return
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if cropRect != nil { applyCrop() } else { delegate?.canvasRequestsConfirm(self) }
            return
        case kVK_Delete, kVK_ForwardDelete:
            deleteSelection()
            return
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            nudgeSelection(keyCode: Int(event.keyCode), large: event.modifierFlags.contains(.shift))
            return
        default:
            break
        }
        if let ch = event.charactersIgnoringModifiers?.lowercased().first,
           let newTool = EditorTool.allCases.first(where: { $0.key == ch }) {
            tool = newTool
            return
        }
        super.keyDown(with: event)
    }

    /// 候補の採用／除外を切り替える
    func toggleCandidate(_ id: UUID) {
        guard let layer = model.state.layer(id), layer.candidate != nil else { return }
        model.perform("候補の採用／除外") { $0.replace(layer.toggledCandidate()) }
        selectedID = id
    }

    /// 一覧などから選択する
    func select(_ id: UUID?) {
        commitTextEditing()
        selectedID = id
    }

    func deleteSelection() {
        guard let id = selectedID else { return }
        model.perform("削除") { $0.remove(id) }
        selectedID = nil
    }

    private func nudgeSelection(keyCode: Int, large: Bool) {
        guard let layer = selectedLayer else { return }
        let step: CGFloat = large ? 10 : 1
        var d = CGVector.zero
        switch keyCode {
        case kVK_LeftArrow: d.dx = -step
        case kVK_RightArrow: d.dx = step
        case kVK_UpArrow: d.dy = -step
        default: d.dy = step
        }
        model.perform("移動") { $0.replace(layer.translated(by: d)) }
    }

    // MARK: - トリミング

    func applyCrop() {
        guard let crop = cropRect else { return }
        var applied = false
        model.perform("トリミング") { state in
            if let cropped = state.cropped(to: crop) {
                state = cropped
                applied = true
            }
        }
        if applied { selectedID = nil }
        cropRect = nil
    }

    func cancelCrop() { cropRect = nil }

    // MARK: - スタイル（ツールバーから）

    /// 選択中のレイヤー、またはこれから作るレイヤーの色
    var currentColor: RGBAColor {
        if let layer = selectedLayer { return layer.color }
        return tool == .mask ? style.maskColor : style.annotationColor
    }

    /// 次に置く番号付き丸印の番号
    var nextBadgeNumber: Int {
        style.badgeNumberOverride ?? model.state.nextBadgeNumber(for: style.annotationColor)
    }

    /// 番号の指定：丸印を選択中ならその番号を変え、そうでなければ次に置く番号にする
    func applyBadgeNumber(_ number: Int) {
        let number = max(1, number)
        if let layer = selectedLayer, case .badge = layer.content {
            model.perform("番号の変更") { $0.replace(layer.withBadgeNumber(number)) }
        } else {
            style.badgeNumberOverride = number
        }
        notify()
    }

    func applyColor(_ color: RGBAColor) {
        if let layer = selectedLayer {
            if layer.isMask { style.maskColor = color } else { style.annotationColor = color }
            model.perform("色の変更") { $0.replace(layer.withColor(color)) }
        } else if tool == .mask {
            style.maskColor = color
        } else {
            style.annotationColor = color
            // 色を変えたら、その色の続きの番号に戻す
            style.badgeNumberOverride = nil
        }
        textField?.textColor = NSColor(cgColor: color.cgColor)
        if var t = editingAnnotation { t.color = color; editingAnnotation = t }
        notify()
    }

    func applyLineWidth(_ width: CGFloat) {
        style.lineWidth = width
        if let layer = selectedLayer, layer.lineWidth != nil {
            model.perform("太さの変更") { $0.replace(layer.withLineWidth(width)) }
        }
        notify()
    }

    func applyFontSize(_ size: CGFloat) {
        style.fontSize = size
        if var t = editingAnnotation {
            t.fontSize = size
            editingAnnotation = t
            updateTextFieldAppearance()
        } else if let layer = selectedLayer, case .text(var t) = layer.content {
            t.fontSize = size
            model.perform("文字サイズの変更") { $0.replace(EditorLayer(id: layer.id, content: .text(t))) }
        }
        notify()
    }

    func applyTextBackground(_ on: Bool) {
        style.textBackground = on
        if var t = editingAnnotation {
            t.hasBackground = on
            editingAnnotation = t
            updateTextFieldAppearance()
        } else if let layer = selectedLayer, case .text(var t) = layer.content {
            t.hasBackground = on
            model.perform("背景の変更") { $0.replace(EditorLayer(id: layer.id, content: .text(t))) }
        }
        notify()
    }

    // MARK: - テキスト入力（NSTextField を重ねる。日本語入力に対応）

    private func beginTextEditing(_ annotation: TextAnnotation, existingID: UUID?) {
        commitTextEditing()
        editingAnnotation = annotation
        editingTextID = existingID

        let field = NSTextField(string: annotation.text)
        field.isBordered = false
        field.isBezeled = false
        field.focusRingType = .none
        field.drawsBackground = true
        field.delegate = self
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.allowsEditingTextAttributes = false
        if let cell = field.cell as? NSTextFieldCell { cell.allowsUndo = false }
        addSubview(field)
        textField = field
        updateTextFieldAppearance()
        window?.makeFirstResponder(field)
        needsDisplay = true
        notify()
    }

    private func updateTextFieldAppearance() {
        guard let field = textField, let t = editingAnnotation else { return }
        field.font = NSFont.systemFont(ofSize: max(8, t.fontSize * scale), weight: .semibold)
        field.textColor = NSColor(cgColor: t.color.cgColor)
        let bg: NSColor = t.hasBackground ? (t.color.isLight ? .black : .white) : NSColor.white.withAlphaComponent(0.6)
        field.backgroundColor = bg
        resizeTextField()
    }

    private func resizeTextField() {
        guard let field = textField, let t = editingAnnotation else { return }
        field.sizeToFit()
        let origin = toView(CGPoint(x: t.origin.x + t.padding, y: t.origin.y + t.padding))
        let width = max(field.frame.width + 12, 60)
        field.frame = CGRect(x: origin.x - 2, y: origin.y - 1, width: width, height: field.frame.height)
    }

    func controlTextDidChange(_ obj: Notification) {
        resizeTextField()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            cancelTextEditing()
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            commitTextEditing()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        commitTextEditing()
    }

    /// 入力中の文字を確定してレイヤーにする
    func commitTextEditing() {
        guard let field = textField, var annotation = editingAnnotation else { return }
        let existingID = editingTextID
        textField = nil
        editingAnnotation = nil
        editingTextID = nil
        let text = field.stringValue
        field.delegate = nil
        field.removeFromSuperview()

        annotation.text = text
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            if let id = existingID {
                model.perform("テキストの削除") { $0.remove(id) }
                selectedID = nil
            }
        } else if let id = existingID {
            model.perform("テキストの編集") { $0.replace(EditorLayer(id: id, content: .text(annotation))) }
        } else {
            let layer = EditorLayer(content: .text(annotation))
            model.perform("テキスト") { $0.layers.append(layer) }
            selectedID = layer.id
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
        notify()
    }

    func cancelTextEditing() {
        guard let field = textField else { return }
        textField = nil
        editingAnnotation = nil
        editingTextID = nil
        field.delegate = nil
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        needsDisplay = true
        notify()
    }

    /// Undo/Redo の直前に、入力中の文字は取り消す（状態の食い違いを防ぐ）
    @objc private func undoWillChange() {
        cancelTextEditing()
        cancelDrag()
    }

    override func layout() {
        super.layout()
        zoom = min(zoom, maxZoom)
        updateTextFieldAppearance()
        window?.invalidateCursorRects(for: self)
        // 倍率の表示を更新する（レイアウト中に他のビューを変えないよう、終わってから）
        DispatchQueue.main.async { [weak self] in self?.notify() }
    }
}
