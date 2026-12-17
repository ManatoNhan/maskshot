import AppKit

/// 画面に重ねる枠なしのパネル。相手のアプリを前面にしたまま操作できる
private final class OverlayPanel: NSPanel {
    init(frame: CGRect, level: NSWindow.Level) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        setFrame(frame, display: false)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    override var canBecomeKey: Bool { true }
}

// MARK: - 範囲の選択

/// 範囲をドラッグで選び、スクロールの方法を選ぶ（still：そのまま 1 枚撮る範囲を選ぶ）
@MainActor
final class RegionSelection {
    struct Choice {
        let region: ScreenRegion
        let automatic: Bool
    }

    enum Purpose { case scroll, still }

    private let purpose: Purpose
    /// 最初から選んでおく範囲（AppKit の座標）
    private let initial: CGRect?

    init(purpose: Purpose = .scroll, initial: CGRect? = nil) {
        self.purpose = purpose
        self.initial = initial
    }

    private var panels: [OverlayPanel] = []
    private var bar: OverlayPanel?
    private var continuation: CheckedContinuation<Choice?, Never>?
    private var region: ScreenRegion?
    private weak var selectedView: SelectionView?

    func run() async -> Choice? {
        await withCheckedContinuation { c in
            continuation = c
            for screen in NSScreen.screens {
                let panel = OverlayPanel(frame: screen.frame, level: .popUpMenu)
                let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
                if purpose == .still {
                    view.minimum = CGSize(width: 8, height: 8)
                    view.prompt = "撮る範囲をドラッグで囲んでください（Esc で取り消し）。次からはこの範囲をそのまま撮ります"
                }
                view.onBegin = { [weak self, weak view] in
                    guard let self else { return }
                    self.closeBar()
                    for p in self.panels where p.contentView !== view { (p.contentView as? SelectionView)?.clear() }
                }
                view.onSelect = { [weak self, weak view] rect in
                    guard let self, let view else { return }
                    self.selectedView = view
                    self.selected(ScreenRegion(screen: screen, rect: rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)))
                }
                panel.contentView = view
                panel.orderFrontRegardless()
                panels.append(panel)
            }
            let mouse = NSEvent.mouseLocation
            (panels.first { $0.frame.contains(mouse) } ?? panels.first)?.makeKey()
            if let initial, let panel = panels.first(where: { $0.frame.contains(CGPoint(x: initial.midX, y: initial.midY)) }),
               let view = panel.contentView as? SelectionView {
                let local = initial.offsetBy(dx: -panel.frame.minX, dy: -panel.frame.minY).intersection(view.bounds)
                if local.width >= view.minimum.width, local.height >= view.minimum.height {
                    panel.makeKey()
                    view.preset(local)
                }
            }
        }
    }

    func cancel() { end(nil) }

    private func end(_ choice: Choice?) {
        closeBar()
        panels.forEach { $0.orderOut(nil) }
        panels = []
        continuation?.resume(returning: choice)
        continuation = nil
    }

    private func closeBar() {
        bar?.orderOut(nil)
        bar = nil
        region = nil
    }

    private func selected(_ region: ScreenRegion) {
        self.region = region
        if purpose == .still {
            let shoot = NSButton(title: "撮影", target: self, action: #selector(chooseManual))
            shoot.keyEquivalent = "\r"
            let reselect = NSButton(title: "選び直す", target: self, action: #selector(chooseReselect))
            let cancel = NSButton(title: "取り消す", target: self, action: #selector(chooseCancel))
            let bar = HUDLayout.panel(with: [shoot, reselect, cancel], level: .popUpMenu + 1)
            HUDLayout.place(bar, near: region)
            bar.makeKeyAndOrderFront(nil)
            self.bar = bar
            return
        }
        let automatic = NSButton(title: "自動でスクロール", target: self, action: #selector(chooseAutomatic))
        automatic.keyEquivalent = "\r"
        let manual = NSButton(title: "自分でスクロール", target: self, action: #selector(chooseManual))
        let reselect = NSButton(title: "選び直す", target: self, action: #selector(chooseReselect))
        let cancel = NSButton(title: "取り消す", target: self, action: #selector(chooseCancel))
        let bar = HUDLayout.panel(with: [automatic, manual, reselect, cancel], level: .popUpMenu + 1)
        HUDLayout.place(bar, near: region)
        bar.makeKeyAndOrderFront(nil)
        self.bar = bar
    }

    @objc private func chooseAutomatic() { if let region { end(Choice(region: region, automatic: true)) } }
    @objc private func chooseManual() { if let region { end(Choice(region: region, automatic: false)) } }
    @objc private func chooseCancel() { end(nil) }
    @objc private func chooseReselect() {
        closeBar()
        selectedView?.clear()
        selectedView?.window?.makeKey()
    }
}

private final class SelectionView: NSView {
    var minimum = CGSize(width: 120, height: 120)
    var prompt = "スクロールする部分だけをドラッグで囲んでください（Esc で取り消し）"
    var onBegin: (() -> Void)?
    var onSelect: ((CGRect) -> Void)?
    /// 選んだ枠をどう動かしているか。辺と角は大きさを変え、内側は全体を動かす
    private struct Grip {
        var left = false, right = false, bottom = false, top = false
        var isMove: Bool { !left && !right && !bottom && !top }
    }

    private static let grab: CGFloat = 7
    private var start: CGPoint?
    private var rect: CGRect?
    /// 枠を調整しているときだけ：動かし始めの枠とつかんだ所
    private var adjusting: (original: CGRect, grip: Grip)?
    private var tooSmall = false

    /// 前回の範囲などを、選んだ状態にする
    func preset(_ rect: CGRect) {
        self.rect = rect.integral
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        onSelect?(self.rect!)
    }

    func clear() {
        start = nil
        rect = nil
        adjusting = nil
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        guard let rect else { return }
        let g = Self.grab
        addCursorRect(rect.insetBy(dx: g, dy: g), cursor: .openHand)
        addCursorRect(CGRect(x: rect.minX - g, y: rect.minY + g, width: 2 * g, height: rect.height - 2 * g), cursor: .resizeLeftRight)
        addCursorRect(CGRect(x: rect.maxX - g, y: rect.minY + g, width: 2 * g, height: rect.height - 2 * g), cursor: .resizeLeftRight)
        addCursorRect(CGRect(x: rect.minX + g, y: rect.minY - g, width: rect.width - 2 * g, height: 2 * g), cursor: .resizeUpDown)
        addCursorRect(CGRect(x: rect.minX + g, y: rect.maxY - g, width: rect.width - 2 * g, height: 2 * g), cursor: .resizeUpDown)
    }

    private func grip(at p: CGPoint) -> Grip? {
        guard let rect, rect.insetBy(dx: -Self.grab, dy: -Self.grab).contains(p) else { return nil }
        var grip = Grip()
        grip.left = abs(p.x - rect.minX) <= Self.grab
        grip.right = !grip.left && abs(p.x - rect.maxX) <= Self.grab
        grip.bottom = abs(p.y - rect.minY) <= Self.grab
        grip.top = !grip.bottom && abs(p.y - rect.maxY) <= Self.grab
        return grip
    }

    override func mouseDown(with event: NSEvent) {
        onBegin?()
        tooSmall = false
        let p = convert(event.locationInWindow, from: nil)
        start = p
        if let rect, let grip = grip(at: p) {
            adjusting = (rect, grip)
            if grip.isMove { NSCursor.closedHand.set() }
        } else {
            adjusting = nil
            rect = nil
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let p = convert(event.locationInWindow, from: nil)
        if let (original, grip) = adjusting {
            let dx = p.x - start.x, dy = p.y - start.y
            var r = original
            if grip.isMove {
                r.origin.x = min(max(r.minX + dx, bounds.minX), bounds.maxX - r.width)
                r.origin.y = min(max(r.minY + dy, bounds.minY), bounds.maxY - r.height)
            } else {
                var minX = r.minX, maxX = r.maxX, minY = r.minY, maxY = r.maxY
                if grip.left { minX = min(minX + dx, maxX - minimum.width) }
                if grip.right { maxX = max(maxX + dx, minX + minimum.width) }
                if grip.bottom { minY = min(minY + dy, maxY - minimum.height) }
                if grip.top { maxY = max(maxY + dy, minY + minimum.height) }
                r = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
            rect = r.integral.intersection(bounds)
        } else {
            rect = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
                .integral.intersection(bounds)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        start = nil
        adjusting = nil
        if let rect, rect.width >= minimum.width, rect.height >= minimum.height {
            onSelect?(rect)
        } else {
            tooSmall = rect != nil
            rect = nil
        }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    /// 枠のすぐ上（入らなければ枠の中の上端）に短い説明を出す
    private func drawHint(_ text: String, above rect: CGRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attributes)
        var box = CGRect(x: rect.minX, y: rect.maxY + 8, width: size.width + 16, height: size.height + 8)
        if box.maxY > bounds.maxY { box.origin.y = rect.maxY - box.height - 8; box.origin.x += 8 }
        box.origin.x = min(max(box.minX, bounds.minX), bounds.maxX - box.width)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 8, y: box.minY + 4), withAttributes: attributes)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()
        if let rect {
            // 完全に透明にすると、その部分のクリックが下のアプリへ抜けてしまう
            NSColor.black.withAlphaComponent(0.01).setFill()
            rect.fill(using: .copy)
            NSColor.controlAccentColor.setStroke()
            let path = NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1))
            path.lineWidth = 2
            path.stroke()
            // 辺と角のつまみ
            let xs = [rect.minX, rect.midX, rect.maxX], ys = [rect.minY, rect.midY, rect.maxY]
            for (i, x) in xs.enumerated() { for (j, y) in ys.enumerated() where !(i == 1 && j == 1) {
                let knob = NSBezierPath(ovalIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
                NSColor.white.setFill()
                knob.fill()
                knob.lineWidth = 1.5
                knob.stroke()
            } }
            if start == nil {
                drawHint("辺や角をドラッグで調整、枠の外をドラッグで選び直し", above: rect)
            }
        } else if start == nil {
            let text = tooSmall ? "範囲が小さすぎます。もう一度ドラッグしてください" : prompt
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 18, weight: .medium), .foregroundColor: NSColor.white]
            let size = (text as NSString).size(withAttributes: attributes)
            let box = CGRect(x: bounds.midX - size.width / 2 - 16, y: bounds.midY - size.height / 2 - 10,
                             width: size.width + 32, height: size.height + 20)
            NSColor.black.withAlphaComponent(0.7).setFill()
            NSBezierPath(roundedRect: box, xRadius: 10, yRadius: 10).fill()
            (text as NSString).draw(at: CGPoint(x: box.minX + 16, y: box.minY + 10), withAttributes: attributes)
        }
    }
}

// MARK: - 撮影中の表示

/// 撮影範囲を示す枠。マウス操作は下のアプリへ通す
@MainActor
final class RegionFrame {
    private let panel: OverlayPanel

    init(_ region: ScreenRegion) {
        panel = OverlayPanel(frame: region.rect.insetBy(dx: -3, dy: -3), level: .statusBar)
        panel.ignoresMouseEvents = true
        let view = NSView()
        view.wantsLayer = true
        view.layer?.borderWidth = 3
        view.layer?.borderColor = NSColor.systemRed.cgColor
        panel.contentView = view
        panel.orderFrontRegardless()
    }

    func close() { panel.orderOut(nil) }
}

/// 進み具合と「完了」「取り消す」
@MainActor
final class ScrollHUD {
    var onFinish: (() -> Void)?
    var onCancel: (() -> Void)?
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private var panel: OverlayPanel!

    /// showsButtons：「完了」「取り消す」を出す。出さないときは説明だけで、マウスは下へ通す
    init(region: ScreenRegion, showsButtons: Bool = true) {
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        detail.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        detail.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [title, detail])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        labels.widthAnchor.constraint(equalToConstant: 310).isActive = true
        var views: [NSView] = [labels]
        if showsButtons {
            views.append(NSButton(title: "完了", target: self, action: #selector(finishPressed)))
            views.append(NSButton(title: "取り消す", target: self, action: #selector(cancelPressed)))
        }
        panel = HUDLayout.panel(with: views, level: .statusBar + 1)
        panel.ignoresMouseEvents = !showsButtons
        HUDLayout.place(panel, near: region)
        panel.orderFrontRegardless()
    }

    func show(_ text: String, detail more: String, isWarning: Bool = false) {
        title.stringValue = text
        title.textColor = isWarning ? .systemOrange : .labelColor
        detail.stringValue = more
    }

    func close() { panel.orderOut(nil) }

    @objc private func finishPressed() { onFinish?() }
    @objc private func cancelPressed() { onCancel?() }
}

@MainActor
private enum HUDLayout {
    static func panel(with views: [NSView], level: NSWindow.Level) -> OverlayPanel {
        let stack = NSStackView(views: views)
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 10
        background.layer?.masksToBounds = true
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
        let panel = OverlayPanel(frame: CGRect(origin: .zero, size: stack.fittingSize), level: level)
        panel.contentView = background
        panel.hasShadow = true
        return panel
    }

    /// 範囲の下、上、右、左の順に空いている所へ。どこにもなければ範囲の中の右下（中央はスクロールを送る位置なので避ける）
    static func place(_ panel: NSPanel, near region: ScreenRegion) {
        let size = panel.frame.size, r = region.rect, gap: CGFloat = 12
        let visible = region.screen.visibleFrame
        let x = min(max(r.midX - size.width / 2, visible.minX + gap), visible.maxX - size.width - gap)
        let y = min(max(r.midY - size.height / 2, visible.minY + gap), visible.maxY - size.height - gap)
        let spots = [
            CGPoint(x: x, y: r.minY - gap - size.height), CGPoint(x: x, y: r.maxY + gap),
            CGPoint(x: r.maxX + gap, y: y), CGPoint(x: r.minX - gap - size.width, y: y),
        ]
        let inside = CGPoint(x: min(r.maxX, visible.maxX) - size.width - gap, y: max(r.minY, visible.minY) + gap)
        panel.setFrameOrigin(spots.first { visible.contains(CGRect(origin: $0, size: size)) } ?? inside)
    }
}

private extension NSWindow.Level {
    static func + (level: NSWindow.Level, offset: Int) -> NSWindow.Level { NSWindow.Level(rawValue: level.rawValue + offset) }
}
