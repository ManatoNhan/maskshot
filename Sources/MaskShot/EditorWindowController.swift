import AppKit
import Combine
import MaskShotCore
import SwiftUI
import UniformTypeIdentifiers

/// 撮影後の編集画面。マスク・注釈・トリミングを行い、確定してから出力する。
///
/// 出力の前に必ず人の確定操作をはさむ：Enter／⌘C／⌘S を押すまでコピーも保存もしない。
final class EditorWindowController: NSWindowController, NSWindowDelegate, EditorCanvasDelegate {
    struct CapturedImage {
        let tempURL: URL
        let image: CGImage
        let pointSize: CGSize
        let capturedAt: Date
        let mode: CaptureMode
        /// 撮影について伝えること（スクロール撮影のつなぎ目など）
        var note: String?
        var source: Source = .capture
    }

    /// 画像の出どころ
    enum Source {
        case capture
        /// 開いた画像ファイル（name は拡張子を除いた名前）
        case file(name: String)
        /// 開いた PDF。pages は縦長の画像の中での各ページの位置
        case pdf(name: String, pages: [PDFPages.Page], pixelsPerPoint: CGFloat)
        /// クリップボードから開いた画像
        case pasted

        var isCapture: Bool { if case .capture = self { return true } else { return false } }
        var isPDF: Bool { if case .pdf = self { return true } else { return false } }
        /// 縦に長い画像になるもの
        var fileName: String? {
            switch self {
            case .capture, .pasted: return nil
            case .file(let name), .pdf(let name, _, _): return name
            }
        }
    }

    private let capture: CapturedImage
    private let settings: AppSettings
    private let output: OutputService
    private let onFinish: (EditorWindowController) -> Void
    private let dictionary = DictionaryStore.shared
    /// 撮り直しの依頼。撮影できたら呼び出し元がこの画面を closeForRetake で閉じる
    var onRetake: ((EditorWindowController) -> Void)?
    var captureMode: CaptureMode { capture.mode }
    let model: EditorModel
    let canvas: EditorCanvasView
    let pixelsPerPoint: CGFloat
    private var isBusy = false
    private var finished = false
    private var labelSubscription: AnyCancellable?
    /// 縦に長い画像（スクロール撮影・PDF）
    private var isTall: Bool { capture.mode == .scroll || capture.source.isPDF }

    // ツールバー
    private let toolControl = NSSegmentedControl()
    private let colorPopup = NSPopUpButton()
    private let widthPopup = NSPopUpButton()
    private let fontPopup = NSPopUpButton()
    private let backgroundCheck = NSButton(checkboxWithTitle: "背景", target: nil, action: nil)
    private let numberLabel = NSTextField(labelWithString: "番号")
    private let numberField = NSTextField()
    private let numberStepper = NSStepper()
    private let undoButton = NSButton()
    private let redoButton = NSButton()
    private let cropApplyButton = NSButton(title: "切り抜く", target: nil, action: nil)
    private let cropCancelButton = NSButton(title: "取り消し", target: nil, action: nil)
    private let infoLabel = NSTextField(labelWithString: "")
    private let zoomControl = NSSegmentedControl()
    private let panelModel = CandidatePanelModel()

    private let lineWidthsPt: [CGFloat] = [2, 3, 4, 6, 8, 12]
    private let fontSizesPt: [CGFloat] = [12, 14, 18, 24, 32, 48, 64]

    init(capture: CapturedImage, settings: AppSettings, output: OutputService,
         onFinish: @escaping (EditorWindowController) -> Void) {
        self.capture = capture
        self.settings = settings
        self.output = output
        self.onFinish = onFinish
        self.model = EditorModel(image: capture.image)
        self.pixelsPerPoint = max(1, CGFloat(capture.image.width) / max(capture.pointSize.width, 1))
        self.canvas = EditorCanvasView(model: model, pixelsPerPoint: pixelsPerPoint)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: CGSize(width: 800, height: 600)),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false
        )
        switch capture.source {
        case .capture: window.title = "スクリーンショットの編集"
        case .pasted: window.title = "クリップボードの画像の編集"
        case .file(let name), .pdf(let name, _, _): window.title = "「\(name)」の編集"
        }
        window.isReleasedWhenClosed = false
        window.minSize = CGSize(width: 1080, height: 480)
        super.init(window: window)
        window.delegate = self

        canvas.delegate = self
        model.onChange = { [weak self] in
            self?.canvas.modelDidChange()
            self?.updateControls()
        }
        panelModel.onToggle = { [weak self] id in self?.canvas.toggleCandidate(id) }
        panelModel.onSelect = { [weak self] id in
            guard let self else { return }
            self.canvas.select(id)
            self.window?.makeFirstResponder(self.canvas)
        }
        panelModel.onSetCategory = { [weak self] category, adopted in self?.setCategory(category, adopted: adopted) }

        panelModel.onRetryLLM = { [weak self] in self?.startLLM() }
        panelModel.onRegister = { [weak self] text, category, always in
            self?.register(text, category: category, always: always)
        }

        panelModel.captureNote = capture.note
        canvas.showsLabels = settings.labelsMasks
        labelSubscription = settings.$labelsMasks.dropFirst().sink { [weak self] on in
            DispatchQueue.main.async { self?.canvas.showsLabels = on }
        }
        buildContent()
        // 初回のレイアウトではウィンドウが中身の最小の高さまで縮められることがある。
        // 先に済ませておき、そのあとで大きさを決める
        window.layoutIfNeeded()
        sizeWindowToFit()
        updateControls()
        startAnalysis()

        // Undo のグループはイベントの終わりに閉じるので、閉じた時点でボタンの状態を更新する
        for name in [Notification.Name.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange,
                     .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(undoStateChanged), name: name, object: model.undoManager)
        }
    }

    @objc private func undoStateChanged() {
        DispatchQueue.main.async { [weak self] in self?.updateControls() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(canvas)
        // 縦に長い画像は、全体表示では小さすぎて読めない。幅に合わせて先頭から見せる
        if isTall {
            window?.layoutIfNeeded()
            canvas.zoomToWidth()
        }
    }

    // MARK: - UI の組み立て

    private func buildContent() {
        guard let window else { return }

        // ツール
        toolControl.segmentCount = EditorTool.allCases.count
        toolControl.trackingMode = .selectOne
        for tool in EditorTool.allCases {
            let i = tool.rawValue
            toolControl.setImage(NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: tool.title), forSegment: i)
            toolControl.setLabel("\(tool.title)", forSegment: i)
            toolControl.setToolTip("\(tool.title)（\(String(tool.key).uppercased())）", forSegment: i)
            toolControl.setImageScaling(.scaleProportionallyDown, forSegment: i)
        }
        toolControl.selectedSegment = canvas.tool.rawValue
        toolControl.target = self
        toolControl.action = #selector(toolChanged)

        // 色
        for (name, color) in RGBAColor.palette {
            colorPopup.addItem(withTitle: name)
            colorPopup.lastItem?.image = swatch(color)
            colorPopup.lastItem?.representedObject = color
        }
        colorPopup.target = self
        colorPopup.action = #selector(colorChanged)
        colorPopup.toolTip = "色"

        for w in lineWidthsPt {
            widthPopup.addItem(withTitle: "太さ \(Int(w))")
            widthPopup.lastItem?.tag = Int(w)
        }
        widthPopup.target = self
        widthPopup.action = #selector(widthChanged)

        for s in fontSizesPt {
            fontPopup.addItem(withTitle: "\(Int(s)) pt")
            fontPopup.lastItem?.tag = Int(s)
        }
        fontPopup.target = self
        fontPopup.action = #selector(fontChanged)

        // 番号付き丸印の番号
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.minimum = 1
        formatter.maximum = 999
        formatter.allowsFloats = false
        numberField.formatter = formatter
        numberField.alignment = .right
        numberField.translatesAutoresizingMaskIntoConstraints = false
        numberField.widthAnchor.constraint(equalToConstant: 44).isActive = true
        numberField.target = self
        numberField.action = #selector(numberFieldChanged)
        numberField.toolTip = "次に置く番号（丸印を選択中はその番号）。色を変えるとその色の続きの番号に戻る"
        numberStepper.minValue = 1
        numberStepper.maxValue = 999
        numberStepper.increment = 1
        numberStepper.valueWraps = false
        numberStepper.target = self
        numberStepper.action = #selector(numberStepperChanged)

        backgroundCheck.target = self
        backgroundCheck.action = #selector(backgroundChanged)
        backgroundCheck.toolTip = "文字の背景を塗る"

        configureIconButton(undoButton, symbol: "arrow.uturn.backward", tip: "元に戻す（⌘Z）", action: #selector(undoPressed))
        configureIconButton(redoButton, symbol: "arrow.uturn.forward", tip: "やり直す（⌘⇧Z）", action: #selector(redoPressed))
        cropApplyButton.target = self
        cropApplyButton.action = #selector(cropApplyPressed)
        cropApplyButton.bezelColor = .controlAccentColor
        cropCancelButton.target = self
        cropCancelButton.action = #selector(cropCancelPressed)

        let topSpacer = NSView()
        topSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let topBar = NSStackView(views: [
            toolControl, colorPopup, widthPopup, fontPopup, backgroundCheck,
            numberLabel, numberField, numberStepper,
            topSpacer, cropCancelButton, cropApplyButton, undoButton, redoButton,
        ])
        topBar.orientation = .horizontal
        topBar.spacing = 8
        topBar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        topBar.translatesAutoresizingMaskIntoConstraints = false

        // 下のバー：確定と出力
        infoLabel.textColor = .secondaryLabelColor
        infoLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let discard = NSButton(title: "破棄", target: self, action: #selector(discardPressed))
        let retake = NSButton(title: "撮り直す", target: self, action: #selector(retakePressed))
        retake.toolTip = "この画像を捨てて、同じ方法（\(capture.mode.displayName)）で撮り直す（⌘R）。撮影を Esc で取り消すと、この画面に戻る"
        retake.isHidden = !capture.source.isCapture
        let copy = NSButton(title: "コピー", target: self, action: #selector(copyPressed))
        let save = NSButton(title: capture.source.isPDF ? "PDF で保存…" : "保存…", target: self, action: #selector(savePressed))
        if capture.source.isPDF { save.toolTip = "ページごとに分けて PDF に戻す（文字のデータは含まない画像だけの PDF）" }
        let confirm = NSButton(title: "確定（\(settings.postAction.displayName)）", target: self, action: #selector(confirmPressed))
        confirm.bezelColor = .controlAccentColor
        let hint = NSTextField(labelWithString: "Enter: 確定　⌘C: コピー　⌘S: 保存　Esc: 選択解除／破棄")
        hint.textColor = .tertiaryLabelColor
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        zoomControl.segmentCount = 3
        zoomControl.trackingMode = .momentary
        zoomControl.setImage(NSImage(systemSymbolName: "minus.magnifyingglass", accessibilityDescription: "縮小"), forSegment: 0)
        zoomControl.setImage(NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: "拡大"), forSegment: 2)
        zoomControl.setToolTip("縮小（⌘−）", forSegment: 0)
        zoomControl.setToolTip("全体を表示（⌘0）", forSegment: 1)
        zoomControl.setToolTip("拡大（⌘＋、ピンチ、⌘＋スクロール）", forSegment: 2)
        zoomControl.setWidth(52, forSegment: 1)
        zoomControl.target = self
        zoomControl.action = #selector(zoomPressed)
        let bottomSpacer = NSView()
        bottomSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let bottomBar = NSStackView(views: [infoLabel, hint, bottomSpacer, zoomControl, retake, discard, copy, save, confirm])
        bottomBar.orientation = .horizontal
        bottomBar.spacing = 8
        bottomBar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 10, right: 12)
        bottomBar.translatesAutoresizingMaskIntoConstraints = false

        canvas.translatesAutoresizingMaskIntoConstraints = false
        let panelHost = NSHostingView(rootView: CandidatePanelView(model: panelModel))
        panelHost.translatesAutoresizingMaskIntoConstraints = false
        // SwiftUI の理想の高さに縛られないようにする（高さはウィンドウに合わせる）
        panelHost.sizingOptions = [.minSize]
        panelHost.widthAnchor.constraint(equalToConstant: 290).isActive = true
        let sideLine = NSBox(); sideLine.boxType = .separator
        sideLine.translatesAutoresizingMaskIntoConstraints = false
        let middle = NSView()
        middle.translatesAutoresizingMaskIntoConstraints = false
        [canvas, sideLine, panelHost].forEach(middle.addSubview)
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: middle.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: middle.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: middle.leadingAnchor),
            sideLine.topAnchor.constraint(equalTo: middle.topAnchor),
            sideLine.bottomAnchor.constraint(equalTo: middle.bottomAnchor),
            sideLine.leadingAnchor.constraint(equalTo: canvas.trailingAnchor),
            sideLine.widthAnchor.constraint(equalToConstant: 1),
            panelHost.topAnchor.constraint(equalTo: middle.topAnchor),
            panelHost.bottomAnchor.constraint(equalTo: middle.bottomAnchor),
            panelHost.leadingAnchor.constraint(equalTo: sideLine.trailingAnchor),
            panelHost.trailingAnchor.constraint(equalTo: middle.trailingAnchor),
        ])
        let topLine = NSBox(); topLine.boxType = .separator; topLine.translatesAutoresizingMaskIntoConstraints = false
        let bottomLine = NSBox(); bottomLine.boxType = .separator; bottomLine.translatesAutoresizingMaskIntoConstraints = false

        // 上下のバーの高さは固定し、残りをすべて画像と一覧に使う。
        // NSStackView は固有サイズを持たず contentHugging が効かないので、制約で明示する
        NSLayoutConstraint.activate([
            topBar.heightAnchor.constraint(equalToConstant: 44),
            bottomBar.heightAnchor.constraint(equalToConstant: 44),
            topLine.heightAnchor.constraint(equalToConstant: 1),
            bottomLine.heightAnchor.constraint(equalToConstant: 1),
            middle.heightAnchor.constraint(greaterThanOrEqualToConstant: 340),
        ])

        let root = NSView()
        [topBar, topLine, middle, bottomLine, bottomBar].forEach(root.addSubview)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topLine.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            topLine.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            middle.topAnchor.constraint(equalTo: topLine.bottomAnchor),
            middle.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            middle.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomLine.topAnchor.constraint(equalTo: middle.bottomAnchor),
            bottomLine.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomLine.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomBar.topAnchor.constraint(equalTo: bottomLine.bottomAnchor),
            bottomBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        window.contentView = root
    }

    private func configureIconButton(_ button: NSButton, symbol: String, tip: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        button.bezelStyle = .texturedRounded
        button.toolTip = tip
        button.target = self
        button.action = action
    }

    private func swatch(_ color: RGBAColor) -> NSImage {
        NSImage(size: CGSize(width: 14, height: 14), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3)
            (NSColor(cgColor: color.cgColor) ?? .black).setFill()
            path.fill()
            NSColor.separatorColor.setStroke()
            path.stroke()
            return true
        }
    }

    private func sizeWindowToFit() {
        guard let window, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame.size
        let chrome: CGFloat = 110 // 上下のバー
        let padding: CGFloat = 32
        let img = capture.pointSize
        let panelWidth: CGFloat = 291
        let maxW = max(visible.width * 0.6, window.minSize.width) - panelWidth
        let maxH = visible.height * 0.65 - chrome
        // 実寸まで。大きく見たいときはウィンドウを広げる（画像も同じ比率で大きくなる）
        let byHeight = isTall ? 1 : (maxH - padding) / max(img.height, 1)
        let scale = min(1, (maxW - padding) / max(img.width, 1), byHeight)
        let width = max(window.minSize.width, img.width * scale + padding + panelWidth)
        let height = max(window.minSize.height, min(img.height * scale, maxH - padding) + padding + chrome)
        window.setContentSize(CGSize(width: width, height: height))
    }

    // MARK: - ツールバーの状態

    private func updateControls() {
        toolControl.selectedSegment = canvas.tool.rawValue

        let selected = canvas.selectedLayer
        let color = canvas.currentColor
        if let index = RGBAColor.palette.firstIndex(where: { $0.color == color }) {
            colorPopup.selectItem(at: index)
        }

        var showWidth = canvas.tool == .arrow || canvas.tool == .frame
        var showText = canvas.tool == .text || canvas.isEditingText
        var showNumber = canvas.tool == .badge
        var number = canvas.nextBadgeNumber
        var widthPx = canvas.style.lineWidth
        var fontPx = canvas.style.fontSize
        var background = canvas.style.textBackground
        if let selected {
            switch selected.content {
            case .arrow(_, _, _, let w), .frame(_, _, let w): showWidth = true; widthPx = w
            case .text(let t): showText = true; fontPx = t.fontSize; background = t.hasBackground
            case .badge(_, let n, _, _): showNumber = true; number = n
            default: break
            }
        }
        colorPopup.isHidden = canvas.tool == .crop && selected == nil
        widthPopup.isHidden = !showWidth
        fontPopup.isHidden = !showText
        backgroundCheck.isHidden = !showText
        [numberLabel, numberField, numberStepper].forEach { $0.isHidden = !showNumber }
        if window?.firstResponder !== numberField.currentEditor() {
            numberField.integerValue = number
        }
        numberStepper.integerValue = number
        selectNearest(in: widthPopup, valuePt: widthPx / pixelsPerPoint)
        selectNearest(in: fontPopup, valuePt: fontPx / pixelsPerPoint)
        backgroundCheck.state = background ? .on : .off

        let cropping = canvas.cropRect != nil
        cropApplyButton.isHidden = !cropping
        cropCancelButton.isHidden = !cropping

        undoButton.isEnabled = model.undoManager.canUndo
        redoButton.isEnabled = model.undoManager.canRedo

        zoomControl.setLabel("\(canvas.zoomPercent)%", forSegment: 1)
        zoomControl.setEnabled(canvas.canZoomOut, forSegment: 0)
        zoomControl.setEnabled(canvas.canZoomIn, forSegment: 2)

        let size = model.state.imageSize
        let masks = model.state.layers.filter(\.isMask).count
        let summary = model.state.candidateSummary
        infoLabel.stringValue = "\(Int(size.width))×\(Int(size.height)) px　マスク \(masks) 件　候補 採用 \(summary.adopted)・除外 \(summary.excluded)"
        panelModel.update(from: model.state, selectedID: canvas.selectedID)
    }

    private func selectNearest(in popup: NSPopUpButton, valuePt: CGFloat) {
        let tags = popup.itemArray.map(\.tag)
        guard let nearest = tags.min(by: { abs(CGFloat($0) - valuePt) < abs(CGFloat($1) - valuePt) }) else { return }
        popup.selectItem(withTag: nearest)
    }

    // MARK: - 表示倍率

    @objc private func zoomPressed() {
        switch zoomControl.selectedSegment {
        case 0: canvas.zoomOut()
        case 1: canvas.zoomToFit()
        default: canvas.zoomIn()
        }
    }

    // メニュー（⌘＋／⌘−／⌘0）からレスポンダチェーン経由で届く
    @objc func zoomImageIn(_ sender: Any?) { canvas.zoomIn() }
    @objc func zoomImageOut(_ sender: Any?) { canvas.zoomOut() }
    @objc func zoomImageToFit(_ sender: Any?) { canvas.zoomToFit() }

    // MARK: - ツールバーの操作

    @objc private func toolChanged() {
        if let tool = EditorTool(rawValue: toolControl.selectedSegment) { canvas.tool = tool }
        window?.makeFirstResponder(canvas)
    }

    @objc private func colorChanged() {
        guard let color = colorPopup.selectedItem?.representedObject as? RGBAColor else { return }
        canvas.applyColor(color)
        if !canvas.isEditingText { window?.makeFirstResponder(canvas) }
    }

    @objc private func widthChanged() {
        canvas.applyLineWidth(CGFloat(widthPopup.selectedTag()) * pixelsPerPoint)
        window?.makeFirstResponder(canvas)
    }

    @objc private func fontChanged() {
        canvas.applyFontSize(CGFloat(fontPopup.selectedTag()) * pixelsPerPoint)
        if !canvas.isEditingText { window?.makeFirstResponder(canvas) }
    }

    @objc private func numberFieldChanged() {
        canvas.applyBadgeNumber(numberField.integerValue)
        window?.makeFirstResponder(canvas)
    }

    @objc private func numberStepperChanged() {
        canvas.applyBadgeNumber(numberStepper.integerValue)
        window?.makeFirstResponder(canvas)
    }

    @objc private func backgroundChanged() {
        canvas.applyTextBackground(backgroundCheck.state == .on)
        if !canvas.isEditingText { window?.makeFirstResponder(canvas) }
    }

    @objc private func undoPressed() {
        model.undoManager.undo()
        window?.makeFirstResponder(canvas)
    }

    @objc private func redoPressed() {
        model.undoManager.redo()
        window?.makeFirstResponder(canvas)
    }

    @objc private func cropApplyPressed() {
        canvas.applyCrop()
        window?.makeFirstResponder(canvas)
    }

    @objc private func cropCancelPressed() {
        canvas.cancelCrop()
        window?.makeFirstResponder(canvas)
    }

    // MARK: - 自動マスク（OCR と正規表現）

    private var isAnalyzing = true

    /// 編集画面を開いたまま裏で OCR をかけ、正規表現と辞書の候補を先に出す。LLM の判定はそのあとに加える
    private func startAnalysis() {
        let image = capture.image
        let pixelsPerPoint = pixelsPerPoint
        let autoMask = settings.autoMask
        let enabled = settings.enabledCategories
        let dict = dictionary.effective
        panelModel.ocrStatus = .running
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let started = Date()
            let result = Result { () -> ([OCRLine], [Finding]) in
                // 自動マスクが OFF でも、文字に合わせたマスクのために位置は調べる
                let lines = try TextRecognizer.recognize(image, pixelsPerPoint: pixelsPerPoint)
                guard autoMask else { return (lines, []) }
                return (lines, AutoMask.detect(in: lines, enabled: enabled, dictionary: dict))
            }
            let elapsed = Date().timeIntervalSince(started)
            DispatchQueue.main.async {
                guard let self, !self.finished else { return }
                self.isAnalyzing = false
                switch result {
                case .success(let (lines, findings)):
                    Log.app.info("OCR・正規表現・辞書：\(lines.count) 行・候補 \(findings.count) 件・\(elapsed, format: .fixed(precision: 2)) 秒")
                    self.model.setOCRLines(lines)
                    self.addFindings(findings)
                    self.panelModel.ocrStatus = autoMask ? .done(lines: lines.count) : .disabled
                    self.startLLM()
                case .failure:
                    Log.app.error("OCR に失敗しました")
                    self.model.setOCRLines([])
                    self.panelModel.ocrStatus = .failed
                }
                self.updateControls()
            }
        }
    }

    /// 確定前に伝える LLM 判定の状況
    private var llmWarning: String? {
        guard !isAnalyzing else { return nil }
        switch panelModel.llmStatus {
        case .off, .done: return nil
        case .running: return "LLM の判定が終わっていません。人名・社名・住所の候補が、まだ出そろっていない可能性があります。"
        case .failed(_, let partial):
            return partial ? "LLM 判定が途中で止まっています。人名・社名・住所を確認してください。"
                : "LLM 判定は実施されていません。人名・社名・住所を確認してください。"
        }
    }

    // MARK: - LLM 判定

    private var llmTask: Task<Void, Never>?
    /// これまでに候補にした検出結果（重ねて出さないため。撮影した画像の行が基準）
    private var knownFindings: [Finding] = []

    private func addFindings(_ findings: [Finding]) {
        guard !findings.isEmpty, let lines = model.ocrLines else { return }
        knownFindings += findings
        model.injectCandidates(CandidateBuilder.build(
            findings: findings, lines: lines,
            imageSize: CGSize(width: capture.image.width, height: capture.image.height), color: canvas.style.maskColor))
    }

    /// OCR の行を LLM に送り、届いた分から候補に加える。失敗しても、それまでの候補で操作を続けられる
    private func startLLM() {
        llmTask?.cancel()
        guard settings.usesLLM, let lines = model.ocrLines else {
            panelModel.llmStatus = .off
            return
        }
        let config = settings.llmConfig
        let backend = settings.llmBackend
        let input = LLMProtocol.inputLines(lines, known: knownFindings)
        let dict = dictionary.effective
        let hints = dict.hints
        let enabled = settings.enabledCategories
        panelModel.isRemoteLLM = settings.sendsOutside
        panelModel.llmStatus = .running
        let started = Date()
        llmTask = Task { @MainActor [weak self] in
            var found = 0
            do {
                let onItems: @Sendable ([LLMItem]) async -> Void = { items in
                    await MainActor.run {
                        guard let self, !self.finished, !Task.isCancelled else { return }
                        for item in items where enabled.contains(item.category) {
                            let new = AutoMask.findings(from: item, in: lines, known: self.knownFindings,
                                                        dictionary: dict)
                            found += new.count
                            self.addFindings(new)
                        }
                    }
                }
                switch backend {
                case .ollama: try await LLMClient.shared.classify(lines: input, hints: hints, config: config, onItems: onItems)
                case .apple: try await AppleLLM.classify(lines: input, hints: hints, onItems: onItems)
                }
                guard let self, !self.finished, !Task.isCancelled else { return }
                self.panelModel.llmStatus = .done(found: found)
            } catch {
                guard let self, !self.finished, !Task.isCancelled else { return }
                self.panelModel.llmStatus = .failed(
                    reason: (error as? LLMError)?.message ?? (error as? AppleLLM.Failure)?.message ?? "問い合わせに失敗しました",
                    partial: found > 0)
            }
            let seconds = Date().timeIntervalSince(started)
            Log.app.info("LLM 判定：\(input.count) 行・候補 \(found) 件・\(seconds, format: .fixed(precision: 1)) 秒")
        }
    }

    // MARK: - 辞書への登録

    func canvas(_ canvas: EditorCanvasView, register text: String, category: CandidateCategory, always: Bool) {
        register(text, category: category, always: always)
    }

    /// 辞書に登録し、いま開いている画像にも反映する
    private func register(_ text: String, category: CandidateCategory, always: Bool) {
        if always {
            dictionary.dictionary.addAlways(text, category: category)
            if let lines = model.ocrLines {
                let one = MaskDictionary(alwaysMask: [.init(text: text, category: category)])
                addFindings(one.detect(in: lines).filter { f in !knownFindings.contains { f.isContained(in: $0) } })
            }
        } else {
            dictionary.dictionary.addNever(text)
        }
        // 同じ文字列の候補を、まとめて採用または除外にする
        let key = TextMatcher.normalized(text)
        model.perform(always ? "常に隠す" : "今後は隠さない") { state in
            for layer in state.layers {
                if let c = layer.candidate, TextMatcher.normalized(c.text) == key {
                    state.replace(layer.withCandidateAdopted(always))
                }
            }
        }
    }

    private func setCategory(_ category: CandidateCategory, adopted: Bool) {
        model.perform(adopted ? "一括採用" : "一括除外") { state in
            for layer in state.layers where layer.candidate?.category == category {
                state.replace(layer.withCandidateAdopted(adopted))
            }
        }
        window?.makeFirstResponder(canvas)
    }

    /// 確定前のまとめ：「採用◯件・除外◯件・未確認のlow候補◯件」。解析中なら警告する
    private func reviewBeforeConfirm(_ proceed: @escaping () -> Void) {
        let summary = model.state.candidateSummary
        guard let window, summary.total > 0 || isAnalyzing || llmWarning != nil else {
            proceed()
            return
        }
        let alert = NSAlert()
        alert.messageText = "この内容で確定しますか？"
        var info = "採用 \(summary.adopted) 件・除外 \(summary.excluded) 件・未確認の low 候補 \(summary.unreviewedLow) 件\n採用中の候補は、不透明の塗りつぶしにして画像に焼き込みます。"
        if isAnalyzing {
            alert.alertStyle = .warning
            info += "\n\n⚠️ 文字の解析が終わっていないため、自動マスクの候補がまだ出ていません。"
        }
        if let llmWarning {
            alert.alertStyle = .warning
            info += "\n\n⚠️ \(llmWarning)"
        }
        alert.informativeText = info
        alert.addButton(withTitle: "確定")
        alert.addButton(withTitle: "戻る")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { proceed() }
        }
    }

    // MARK: - EditorCanvasDelegate

    func canvasRequestsConfirm(_ canvas: EditorCanvasView) { confirmPressed() }
    func canvasRequestsDiscard(_ canvas: EditorCanvasView) { confirmDiscard() }
    func canvasStateDidChange(_ canvas: EditorCanvasView) { updateControls() }

    // MARK: - メニューから届く操作（レスポンダチェーン経由）

    /// ⌘C：文字入力中でなければ「確定してコピー」
    @objc func copy(_ sender: Any?) { copyPressed() }
    /// ⌘S
    @objc func saveDocument(_ sender: Any?) { savePressed() }
    /// ⌘R
    @objc func retakeCapture(_ sender: Any?) { if capture.source.isCapture { retakePressed() } }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        model.undoManager
    }

    // MARK: - 確定と出力

    @objc private func confirmPressed() {
        perform(copy: settings.postAction.copies, save: settings.postAction.saves)
    }

    @objc private func copyPressed() { perform(copy: true, save: false) }
    @objc private func savePressed() { perform(copy: false, save: true) }
    @objc private func discardPressed() { confirmDiscard() }

    // MARK: - 撮り直し

    /// 画面をいったん隠して撮影する。取り消したら元の画面に戻れるよう、この時点では何も捨てない
    @objc private func retakePressed() {
        guard !isBusy, capture.source.isCapture, let window, window.attachedSheet == nil, let onRetake else { return }
        canvas.commitTextEditing()
        isBusy = true
        window.orderOut(nil)
        onRetake(self)
    }

    /// 撮影を取り消したとき：編集内容をそのままにして戻る
    func returnFromRetake() {
        isBusy = false
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(canvas)
    }

    /// 新しい画像が撮れたとき：この画面を閉じる（原本は呼び出し元が消す）
    func closeForRetake() { finish() }

    /// 確定処理：レイヤーを焼き込んだ画像を作る
    func flatten(format: OutputFormat) throws -> Data {
        try flattenImage(format: format).data
    }

    private func flattenImage(format: OutputFormat) throws -> (image: CGImage, data: Data) {
        let state = model.state
        let labels = settings.labelsMasks ? MaskLabeler.labels(for: state.layers) : [:]
        let overlay = LayerRenderer.exportOverlay(layers: state.layers, imageHeight: state.image.height, labels: labels)
        return try ImageExporter.export(base: state.image, format: format, overlay: overlay)
    }

    /// 保存するもの：PDF ならページごとに切り分けた PDF、それ以外は設定の形式の画像
    private struct SaveFile {
        let data: Data
        let fileName: String?
        let contentType: UTType
        let format: OutputFormat
    }

    private func perform(copy: Bool, save: Bool) {
        guard !isBusy, window?.attachedSheet == nil else { return }
        canvas.commitTextEditing()
        if canvas.cropRect != nil { canvas.cancelCrop() }
        reviewBeforeConfirm { [weak self] in self?.output(copy: copy, save: save) }
    }

    private func output(copy: Bool, save: Bool) {
        guard !isBusy else { return }
        isBusy = true
        let format = settings.outputFormat

        let png: Data
        let file: SaveFile
        do {
            let flat = try flattenImage(format: .png)
            png = flat.data
            switch capture.source {
            case .pdf(let name, let pages, let ppp):
                let current = PDFPages.pages(pages, croppedAt: model.state.cropOrigin, imageSize: model.state.imageSize)
                guard let pdf = PDFPages.makePDF(from: flat.image, pages: current, pixelsPerPoint: ppp) else {
                    throw ImageExporter.ExportError.cannotEncode
                }
                file = SaveFile(data: pdf, fileName: "\(name)_masked.pdf", contentType: .pdf, format: format)
            case .file(let name):
                let data = format == .png ? png : try flatten(format: format)
                file = SaveFile(data: data, fileName: "\(name)_masked.\(format.fileExtension)",
                                contentType: format.contentType, format: format)
            case .capture, .pasted:
                let data = format == .png ? png : try flatten(format: format)
                file = SaveFile(data: data, fileName: nil, contentType: format.contentType, format: format)
            }
        } catch {
            isBusy = false
            showError("画像の書き出しに失敗しました。")
            return
        }

        if copy {
            output.copyToPasteboard(pngData: png)
        }

        guard save else {
            finishConfirmed()
            return
        }

        output.save(data: file.data, format: file.format, date: capture.capturedAt, fileName: file.fileName,
                    contentType: file.contentType, presentingWindow: window) { [weak self] result in
            guard let self else { return }
            self.isBusy = false
            switch result {
            case .success(.some):
                self.finishConfirmed()
            case .success(.none):
                break // 保存ダイアログを取り消した。画面は閉じずに残す
            case .failure(let error):
                if case OutputService.OutputError.folderUnavailable = error {
                    self.showError(error.localizedDescription) {
                        self.fallbackToSavePanel(file)
                    }
                } else {
                    self.showError(error.localizedDescription)
                }
            }
        }
    }

    private func fallbackToSavePanel(_ file: SaveFile) {
        isBusy = true
        let name = file.fileName ?? FileNameTemplate(settings.fileNameTemplate).fileName(for: capture.capturedAt, format: file.format)
        output.presentSavePanel(data: file.data, contentType: file.contentType, fileName: name,
                                presentingWindow: window) { [weak self] result in
            guard let self else { return }
            self.isBusy = false
            switch result {
            case .success(.some): self.finishConfirmed()
            case .success(.none): break
            case .failure(let error): self.showError(error.localizedDescription)
            }
        }
    }

    /// 確定して閉じる。設定で ON のときだけ原本を残す（破棄・撮り直しでは残さない）。
    /// 開いたファイルは元のファイルが残っているので、原本は作らない
    private func finishConfirmed() {
        guard settings.keepsOriginal, capture.source.isCapture, let folder = settings.originalFolderURL else {
            finish()
            return
        }
        do {
            try OriginalKeeper.keep(capture.tempURL, in: folder, date: capture.capturedAt,
                                    template: FileNameTemplate(settings.fileNameTemplate))
            finish()
        } catch {
            Log.app.error("原本を残せませんでした")
            showError("マスク済みの画像は出力しましたが、原本を残せませんでした。設定の保存フォルダを確認してください。") { [weak self] in
                self?.finish()
            }
        }
    }

    private func confirmDiscard() {
        guard !isBusy, let window, window.attachedSheet == nil else { return }
        canvas.cancelTextEditing()
        let alert = NSAlert()
        alert.messageText = "このスクリーンショットを破棄しますか？"
        alert.informativeText = "コピーも保存もせずに閉じます。元に戻せません。"
        alert.addButton(withTitle: "破棄")
        alert.addButton(withTitle: "キャンセル")
        alert.buttons.first?.hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.finish() }
        }
    }

    private func showError(_ message: String, then: (() -> Void)? = nil) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.beginSheetModal(for: window) { _ in then?() }
    }

    /// 確定・破棄のどちらでも、呼び出し元で原本（一時ファイル）を消す
    private func finish() {
        guard !finished else { return }
        finished = true
        llmTask?.cancel()
        isBusy = false
        model.undoManager.removeAllActions()
        window?.orderOut(nil)
        window?.close()
        onFinish(self)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if finished { return true }
        confirmDiscard()
        return false
    }
}

#if DEBUG
extension EditorWindowController {
    /// 開発用：サンプルのレイヤーを置き、ウィンドウの中身と書き出し結果を画像にする
    func debugSnapshot(to url: URL, exportURL: URL) {
        let ppp = pixelsPerPoint
        let layers: [EditorLayer] = [
            EditorLayer(content: .mask(rect: CGRect(x: 105 * ppp, y: 72 * ppp, width: 95 * ppp, height: 30 * ppp), color: .black)),
            EditorLayer(content: .arrow(start: CGPoint(x: 600 * ppp, y: 300 * ppp), end: CGPoint(x: 420 * ppp, y: 160 * ppp),
                                        color: .red, lineWidth: 4 * ppp)),
            EditorLayer(content: .badge(center: CGPoint(x: 620 * ppp, y: 310 * ppp), number: 1, radius: 13 * ppp, color: .red)),
            EditorLayer(content: .text(TextAnnotation(origin: CGPoint(x: 480 * ppp, y: 380 * ppp), text: "ここを確認",
                                                      fontSize: 18 * ppp, color: .red, hasBackground: true))),
            EditorLayer(content: .frame(rect: CGRect(x: 300 * ppp, y: 60 * ppp, width: 160 * ppp, height: 60 * ppp),
                                        color: .red, lineWidth: 3 * ppp)),
        ]
        if ProcessInfo.processInfo.environment["MASKSHOT_DEBUG_LABELS"] != nil { settings.labelsMasks = true }
        // MASKSHOT_DEBUG_CLEAN を付けると、注釈を足さず候補もそのままにする（紹介用のサンプル画像を作るとき）
        if ProcessInfo.processInfo.environment["MASKSHOT_DEBUG_CLEAN"] == nil {
            model.perform("debug") { $0.layers.append(contentsOf: layers) }
            // 候補を 1 件だけ除外して、表示の違いを見る
            if let first = model.state.layers.first(where: { $0.candidate != nil }) { canvas.toggleCandidate(first.id) }
        }
        canvas.select(nil)
        canvas.tool = .select
        window?.appearance = NSAppearance(named: .aqua)
        window?.contentView?.layoutSubtreeIfNeeded()
        guard let view = window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        try? view.dataWithPDF(inside: view.bounds).write(to: url.deletingPathExtension().appendingPathExtension("pdf"))
        try? flatten(format: .png).write(to: exportURL)
        if case .pdf(_, let pages, let ppp) = capture.source, let flat = try? flattenImage(format: .png),
           let pdf = PDFPages.makePDF(from: flat.image, pages: PDFPages.pages(pages, croppedAt: model.state.cropOrigin,
                                                                               imageSize: model.state.imageSize), pixelsPerPoint: ppp) {
            try? pdf.write(to: exportURL.deletingPathExtension().appendingPathExtension("pdf"))
        }

        // 拡大した状態も書き出す
        for _ in 0..<4 { canvas.zoomIn() }
        view.layoutSubtreeIfNeeded()
        guard let zoomed = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: zoomed)
        try? zoomed.representation(using: .png, properties: [:])?
            .write(to: url.deletingPathExtension().appendingPathExtension("zoom.png"))
    }
}
#endif
