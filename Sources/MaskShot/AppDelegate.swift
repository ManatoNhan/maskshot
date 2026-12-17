import AppKit
import Combine
import ImageIO
import MaskShotCore
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let settings = AppSettings.shared
    private let hotKeyStatus = HotKeyStatus.shared
    private let tempStore = TempCaptureStore(
        // 開発用の --edit で起動したときは、常駐中のアプリの原本を掃除しないよう別フォルダにする
        folderName: CommandLine.arguments.contains("--edit") ? "MaskShotCaptures-dev" : "MaskShotCaptures")
    private let captureService = CaptureService()
    private let scrollCapture = ScrollCaptureService()
    private lazy var outputService = OutputService(settings: settings)

    private var statusItem: NSStatusItem?
    private var settingsWindow: SettingsWindowController?
    private var setupWindow: SetupWindowController?
    private var areaSelection: RegionSelection?
    private var editors: [EditorWindowController] = []
    private var cancellables: Set<AnyCancellable> = []

    // MARK: - 起動・終了

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 前回の終了時に残った原本を掃除する
        let removed = tempStore.sweep()
        if removed > 0 { Log.app.info("残っていた一時ファイルを \(removed) 件削除しました") }

        // OCR のモデルを先に読み込んでおく（初回の撮影で待たないように）
        DispatchQueue.global(qos: .utility).async { TextRecognizer.warmUp() }

        setUpMainMenu()
        setUpStatusItem()
        registerHotKeys()
        chooseDefaultLLMBackend()

        settings.$shortcuts
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.registerHotKeys() }
            .store(in: &cancellables)

        ShortcutRecorderButton.onRecordingChanged = { [weak self] recording in
            if recording { HotKeyCenter.shared.unregisterAll() } else { self?.registerHotKeys() }
        }

        // 開発用：`MaskShot --edit <画像>` で、撮影せずに既存の画像を編集画面で開く
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--edit"), i + 1 < args.count {
            openFiles([URL(fileURLWithPath: args[i + 1])])
            #if DEBUG
            if let j = args.firstIndex(of: "--snapshot"), j + 2 < args.count {
                let shot = URL(fileURLWithPath: args[j + 1]), exported = URL(fileURLWithPath: args[j + 2])
                DispatchQueue.main.asyncAfter(deadline: .now() + 50) {
                    self.editors.last?.debugSnapshot(to: shot, exportURL: exported)
                    self.tempStore.sweep()
                    exit(0)
                }
            }
            #endif
            return
        }

        #if DEBUG
        // 開発用：`MaskShot --setup-snapshot <png>` でセットアップの画面を画像にする
        if let i = args.firstIndex(where: { $0 == "--setup-snapshot" || $0 == "--dictionary-snapshot" }), i + 1 < args.count {
            let dictionary = args[i] == "--dictionary-snapshot"
            if dictionary { DictionaryWindowController.shared.present() } else { openSetup() }
            NSApp.appearance = NSAppearance(named: .aqua)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                let window = dictionary ? DictionaryWindowController.shared.window : self.setupWindow?.window
                if let view = window?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
                }
                exit(0)
            }
            return
        }
        #endif
        if !settings.didShowSetup {
            // 初回：画面収録の許可・Ollama・モデルをまとめて確かめる
            settings.didShowSetup = true
            DispatchQueue.main.async { self.openSetup() }
        } else if !PermissionGuide.hasScreenCaptureAccess {
            DispatchQueue.main.async { PermissionGuide.showGuide() }
        }
    }

    /// LLM 判定に使うものを、まだ選んでいなければ決める：Ollama が動いていれば Ollama、なければ Apple Intelligence。
    /// どちらも使えなければ決めずにおく（後で Ollama を入れたときに、そちらを使えるように）
    private func chooseDefaultLLMBackend() {
        guard !settings.hasChosenLLMBackend else { return }
        let config = settings.llmConfig
        Task { @MainActor in
            let models = await SetupModel.ollamaModels(config: config)
            guard !self.settings.hasChosenLLMBackend else { return }
            if models != nil {
                self.settings.llmBackend = .ollama
            } else if AppleLLM.isAvailable {
                self.settings.llmBackend = .apple
            }
        }
    }

    // MARK: - ファイルを開く

    /// Finder の「このアプリケーションで開く」やアイコンへのドロップ
    func application(_ application: NSApplication, open urls: [URL]) {
        openFiles(urls)
    }

    @objc private func chooseFiles() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        panel.allowsMultipleSelection = true
        panel.message = "隠したい画像または PDF を選んでください。元のファイルは変更しません。"
        panel.prompt = "開く"
        guard panel.runModal() == .OK else { return }
        openFiles(panel.urls)
    }

    private func openFiles(_ urls: [URL]) {
        for url in urls {
            let type = UTType(filenameExtension: url.pathExtension.lowercased())
            if type?.conforms(to: .pdf) == true {
                openPDF(url)
            } else {
                openImageFile(url)
            }
        }
    }

    /// 元のファイルは変更しない。一時フォルダにコピーしてから開く（撮影した原本と同じ扱いにする）
    private func openImageFile(_ source: URL) {
        guard let src = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(src) > 0,
              CGImageSourceCreateImageAtIndex(src, 0, nil) != nil else {
            showError("「\(source.lastPathComponent)」は画像として開けませんでした。")
            return
        }
        do {
            let url = try tempStore.makeCaptureURL()
            try FileManager.default.copyItem(at: source, to: url)
            openEditor(tempURL: url, capturedAt: Date(), mode: .area,
                       source: .file(name: source.deletingPathExtension().lastPathComponent))
        } catch {
            showError("「\(source.lastPathComponent)」を開けませんでした。")
        }
    }

    /// PDF はページを縦に並べた 1 枚の画像にして開く。ページが多いときは画面を分ける
    private func openPDF(_ source: URL) {
        let name = source.deletingPathExtension().lastPathComponent
        let doc: CGPDFDocument
        do {
            doc = try PDFPages.open(source)
        } catch PDFPages.Failure.locked {
            showError("「\(source.lastPathComponent)」はパスワードで保護されているため開けません。")
            return
        } catch {
            showError("「\(source.lastPathComponent)」を PDF として開けませんでした。")
            return
        }
        let count = doc.numberOfPages
        let chunks = PDFPages.chunks(pageCount: count, scale: 2) { n in
            doc.page(at: n).map(PDFPages.size(of:)) ?? CGSize(width: 595, height: 842)
        }
        if chunks.count > 1 {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "\(count) ページあります。\(chunks.count) つの画面に分けて開きます"
            alert.informativeText = chunks.map { "\($0.lowerBound)〜\($0.upperBound) ページ" }.joined(separator: "、")
                + "\n\n1 つの画面で扱えるのは \(PDFPages.pagesPerEditor) ページほどまでです。保存も画面ごとに別の PDF になります。"
            alert.addButton(withTitle: "開く")
            alert.addButton(withTitle: "キャンセル")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        for chunk in chunks {
            let label = chunks.count > 1 ? "\(name)_p\(chunk.lowerBound)-\(chunk.upperBound)" : name
            let url: URL
            do { url = try tempStore.makeCaptureURL() } catch {
                showError("一時フォルダを作れませんでした。")
                return
            }
            Task { @MainActor in
                let rendered = await Task.detached(priority: .userInitiated) { () -> (pages: [PDFPages.Page], scale: CGFloat)? in
                    guard let doc = try? PDFPages.open(source) else { return nil }
                    let scale = PDFPages.scale(for: doc, pages: chunk)
                    guard let r = try? PDFPages.render(doc, pages: chunk, scale: scale),
                          Self.writePNG(r.image, dpi: 72 * scale, to: url) else { return nil }
                    return (r.pages, scale)
                }.value
                guard let rendered else {
                    self.tempStore.remove(url)
                    self.showError("「\(source.lastPathComponent)」のページを画像にできませんでした。")
                    return
                }
                self.openEditor(tempURL: url, capturedAt: Date(), mode: .area,
                                source: .pdf(name: label, pages: rendered.pages, pixelsPerPoint: rendered.scale))
            }
        }
    }

    /// クリップボードの画像（またはファイル）を開く
    @objc private func openClipboard() {
        let pasteboard = NSPasteboard.general
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            openFiles(urls)
            return
        }
        let data = pasteboard.data(forType: .png)
            ?? pasteboard.data(forType: .tiff).flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
        guard let data else {
            showError("クリップボードに画像がありません。")
            return
        }
        do {
            let url = try tempStore.makeCaptureURL()
            try data.write(to: url, options: .atomic)
            openEditor(tempURL: url, capturedAt: Date(), mode: .area, source: .pasted)
        } catch {
            showError("クリップボードの画像を開けませんでした。")
        }
    }

    nonisolated private static func writePNG(_ image: CGImage, dpi: CGFloat, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(destination, image, [
            kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi,
        ] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    // MARK: - メニューバーのアイコンへのドロップ

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedURLs(sender).isEmpty ? [] : .copy
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedURLs(sender)
        guard !urls.isEmpty else { return false }
        DispatchQueue.main.async { self.openFiles(urls) }
        return true
    }

    private func droppedURLs(_ sender: NSDraggingInfo) -> [URL] {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { url in
            guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
            return type.conforms(to: .image) || type.conforms(to: .pdf)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !editors.isEmpty else { return .terminateNow }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "未確定のスクリーンショットが \(editors.count) 件あります"
        alert.informativeText = "終了すると、コピーも保存もせずに破棄します。"
        alert.addButton(withTitle: "破棄して終了")
        alert.addButton(withTitle: "キャンセル")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyCenter.shared.unregisterAll()
        tempStore.sweep()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - 撮影

    @objc private func captureArea() { startCapture(.area) }
    @objc private func captureWindow() { startCapture(.window) }
    @objc private func captureFullScreen() { startCapture(.fullScreen) }
    @objc private func captureScroll() { startCapture(.scroll) }
    @objc private func captureLastArea() { startCapture(.sameArea) }
    @objc private func chooseSameArea() { startCapture(.sameArea, reselect: true) }

    /// replacing：撮り直しのとき、撮影できたら閉じる画面。取り消したら元の画面に戻す
    /// reselect：前回の範囲での撮影で、範囲を選び直す
    private func startCapture(_ mode: CaptureMode, replacing old: EditorWindowController? = nil, reselect: Bool = false) {
        if scrollCapture.isCapturing, mode == .scroll, old == nil { scrollCapture.finishEarly() }
        guard !captureService.isCapturing, !scrollCapture.isCapturing, areaSelection == nil else {
            old?.returnFromRetake()
            return
        }
        guard PermissionGuide.hasScreenCaptureAccess else {
            old?.returnFromRetake()
            PermissionGuide.showGuide()
            return
        }
        // 範囲を選んでいるあいだに、LLM をメモリに読み込ませておく（画面の内容は送らない）
        if settings.usesLLM {
            if settings.llmBackend == .apple {
                AppleLLM.warmUp()
            } else {
                let config = settings.llmConfig
                Task.detached(priority: .utility) { await LLMClient.shared.warmUp(config) }
            }
        }
        let url: URL
        do {
            url = try tempStore.makeCaptureURL()
        } catch {
            old?.returnFromRetake()
            showError("一時フォルダを作れませんでした。")
            return
        }
        let capturedAt = Date()
        let finished: (Result<Bool, Error>, String?) -> Void = { [weak self] result, note in
            guard let self else { return }
            switch result {
            case .success(true):
                if self.openEditor(tempURL: url, capturedAt: capturedAt, mode: mode, note: note) {
                    old?.closeForRetake()
                } else {
                    old?.returnFromRetake()
                }
            case .success(false):
                self.tempStore.remove(url) // 取り消し
                old?.returnFromRetake()
            case .failure(let error):
                self.tempStore.remove(url)
                old?.returnFromRetake()
                self.showError(error.localizedDescription)
            }
        }
        if mode == .sameArea {
            captureSameArea(to: url, reselect: reselect, finished: finished)
            return
        }
        guard mode == .scroll else {
            captureService.capture(mode, to: url) { finished($0, nil) }
            return
        }
        Task { @MainActor in
            do {
                switch try await scrollCapture.capture(to: url) {
                case .cancelled: finished(.success(false), nil)
                case .captured(let note): finished(.success(true), note)
                }
            } catch {
                finished(.failure(error), nil)
            }
        }
    }

    /// 前回の範囲で撮る。範囲がまだない・画面の外になった・選び直すときは、先に範囲を選ぶ
    private func captureSameArea(to url: URL, reselect: Bool, finished: @escaping (Result<Bool, Error>, String?) -> Void) {
        let mainHeight = NSScreen.screens.first?.frame.maxY ?? 0
        // 保存は CGEvent の座標（左上原点）、画面の選択は AppKit の座標（左下原点）
        func appKitRect(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height) }
        let saved = settings.lastRegion
        let onScreen = saved.map { r in
            let a = appKitRect(r)
            return NSScreen.screens.contains { $0.frame.contains(CGPoint(x: a.midX, y: a.midY)) }
        } ?? false
        if let saved, onScreen, !reselect {
            captureService.capture(rect: saved, to: url) { finished($0, nil) }
            return
        }
        let selection = RegionSelection(purpose: .still, initial: saved.map(appKitRect))
        areaSelection = selection
        HotKeyCenter.shared.register(id: 901, shortcut: Shortcut(keyCode: 53, modifiers: [])) { [weak selection] in
            MainActor.assumeIsolated { selection?.cancel() }
        }
        Task { @MainActor in
            let choice = await selection.run()
            HotKeyCenter.shared.unregister(id: 901)
            self.areaSelection = nil
            guard let choice else {
                finished(.success(false), nil)
                return
            }
            let r = choice.region.rect
            let rect = CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height)
            self.settings.lastRegion = rect
            // 範囲を選ぶ画面が消えてから撮る
            try? await Task.sleep(for: .milliseconds(200))
            self.captureService.capture(rect: rect, to: url) { finished($0, nil) }
        }
    }

    @discardableResult
    private func openEditor(tempURL: URL, capturedAt: Date, mode: CaptureMode, note: String? = nil,
                            source: EditorWindowController.Source = .capture) -> Bool {
        guard let image = ImageExporter.loadImage(at: tempURL) else {
            tempStore.remove(tempURL)
            showError("撮影した画像を読み込めませんでした。")
            return false
        }
        let pointSize = ImageExporter.pointSize(of: tempURL, pixelWidth: image.width, pixelHeight: image.height)
        let capture = EditorWindowController.CapturedImage(
            tempURL: tempURL, image: image, pointSize: pointSize, capturedAt: capturedAt, mode: mode, note: note,
            source: source
        )
        let controller = EditorWindowController(
            capture: capture, settings: settings, output: outputService
        ) { [weak self] finished in
            guard let self else { return }
            // 確定・破棄のどちらでも原本を削除する
            if !self.tempStore.remove(tempURL) {
                Log.app.error("一時ファイルの削除に失敗しました")
            }
            self.editors.removeAll { $0 === finished }
        }
        controller.onRetake = { [weak self] editor in
            // 隠した編集画面が写り込まないよう、画面から消えるのを待ってから撮る
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                self?.startCapture(editor.captureMode, replacing: editor)
            }
        }
        editors.append(controller)
        controller.present()
        return true
    }

    // MARK: - ショートカット

    private func registerHotKeys() {
        HotKeyCenter.shared.unregisterAll()
        var failed: Set<CaptureMode> = []
        for (index, mode) in CaptureMode.allCases.enumerated() {
            guard let shortcut = settings.shortcut(for: mode) else { continue }
            let ok = HotKeyCenter.shared.register(id: UInt32(index + 1), shortcut: shortcut) { [weak self] in
                self?.startCapture(mode)
            }
            if !ok { failed.insert(mode) }
        }
        hotKeyStatus.failedModes = failed
    }

    // MARK: - メニュー

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "MaskShot")
            button.image?.isTemplate = true
            // 画像や PDF をアイコンにドロップして開けるようにする（ウインドウがドラッグを delegate に渡す）
            button.window?.registerForDraggedTypes([.fileURL])
            button.window?.delegate = self
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        menu.removeAllItems()
        let captures: [(CaptureMode, Selector)] = [
            (.area, #selector(captureArea)),
            (.window, #selector(captureWindow)),
            (.fullScreen, #selector(captureFullScreen)),
            (.scroll, #selector(captureScroll)),
            (.sameArea, #selector(captureLastArea)),
        ]
        for (mode, selector) in captures {
            let item = NSMenuItem(title: mode.displayName, action: selector, keyEquivalent: "")
            item.target = self
            if let (key, flags) = KeyNames.menuKeyEquivalent(for: settings.shortcut(for: mode)) {
                item.keyEquivalent = key
                item.keyEquivalentModifierMask = flags
            }
            menu.addItem(item)
        }
        if settings.lastRegion != nil {
            let reselect = NSMenuItem(title: "前回の範囲を選び直す…", action: #selector(chooseSameArea), keyEquivalent: "")
            reselect.target = self
            reselect.indentationLevel = 1
            menu.addItem(reselect)
        }
        menu.addItem(.separator())
        let open = NSMenuItem(title: "画像・PDF を開く…", action: #selector(chooseFiles), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let paste = NSMenuItem(title: "クリップボードの画像を開く", action: #selector(openClipboard), keyEquivalent: "")
        paste.target = self
        menu.addItem(paste)
        menu.addItem(.separator())
        if !PermissionGuide.hasScreenCaptureAccess {
            let permission = NSMenuItem(title: "画面収録の許可が必要です…", action: #selector(showPermissionGuide), keyEquivalent: "")
            permission.target = self
            menu.addItem(permission)
        }
        let dictionaryItem = NSMenuItem(title: "辞書…", action: #selector(openDictionary), keyEquivalent: "")
        dictionaryItem.target = self
        menu.addItem(dictionaryItem)
        let setupItem = NSMenuItem(title: "セットアップの確認…", action: #selector(openSetup), keyEquivalent: "")
        setupItem.target = self
        menu.addItem(setupItem)
        let settingsItem = NSMenuItem(title: "設定…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "MaskShot を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func openDictionary() { DictionaryWindowController.shared.present() }

    @objc private func openSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(settings: settings, hotKeyStatus: hotKeyStatus)
        }
        settingsWindow?.present()
    }

    @objc private func openSetup() {
        if setupWindow == nil { setupWindow = SetupWindowController(settings: settings) }
        setupWindow?.present()
    }

    @objc private func showPermissionGuide() {
        PermissionGuide.showGuide()
    }

    /// Dock に出ないアプリでも、テキスト欄で ⌘C／⌘V などが効くようにメインメニューを用意する
    private func setUpMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "設定…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "MaskShot を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "ファイル")
        fileMenu.addItem(withTitle: "画像・PDF を開く…", action: #selector(chooseFiles), keyEquivalent: "o").target = self
        fileMenu.addItem(withTitle: "保存…", action: Selector(("saveDocument:")), keyEquivalent: "s")
        fileMenu.addItem(withTitle: "撮り直す", action: #selector(EditorWindowController.retakeCapture(_:)), keyEquivalent: "r")
        fileItem.submenu = fileMenu
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "編集")
        editMenu.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "やり直す", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "表示")
        viewMenu.addItem(withTitle: "拡大", action: #selector(EditorWindowController.zoomImageIn(_:)), keyEquivalent: "+")
        // Shift を押さずに「＋」のキーを押した場合（US 配列は =、JIS 配列は ;）
        for key in ["=", ";"] {
            let alias = viewMenu.addItem(withTitle: "拡大", action: #selector(EditorWindowController.zoomImageIn(_:)), keyEquivalent: key)
            alias.isHidden = true
            alias.allowsKeyEquivalentWhenHidden = true
        }
        viewMenu.addItem(withTitle: "縮小", action: #selector(EditorWindowController.zoomImageOut(_:)), keyEquivalent: "-")
        viewMenu.addItem(withTitle: "全体を表示", action: #selector(EditorWindowController.zoomImageToFit(_:)), keyEquivalent: "0")
        viewItem.submenu = viewMenu
        main.addItem(viewItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "ウインドウ")
        windowMenu.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
    }

    private func showError(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.runModal()
    }
}
