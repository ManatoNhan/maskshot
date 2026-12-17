import AppKit
import Carbon.HIToolbox
import MaskShotCore
import SwiftUI

/// クリックしてからキーを押すとショートカットを記録するボタン。
final class ShortcutRecorderButton: NSButton {
    var shortcut: Shortcut? { didSet { updateTitle() } }
    var onChange: ((Shortcut) -> Void)?
    /// 記録中はグローバルショートカットを止める（押したキーで撮影が始まらないように）
    static var onRecordingChanged: ((Bool) -> Void)?

    private var monitor: Any?
    private var isRecording = false { didSet { updateTitle() } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .push
        target = self
        action = #selector(toggleRecording)
        setContentHuggingPriority(.required, for: .horizontal)
        updateTitle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.width = max(size.width, 150)
        return size
    }

    deinit { stopRecording() }

    private func updateTitle() {
        title = isRecording ? "キーを押してください…" : KeyNames.display(shortcut)
    }

    @objc private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        isRecording = true
        Self.onRecordingChanged?(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseDown {
                // ボタンの外をクリックしたら取り消し
                if event.window != self.window || !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
                    self.stopRecording()
                }
                return event
            }
            if Int(event.keyCode) == kVK_Escape {
                self.stopRecording()
                return nil
            }
            let candidate = Shortcut(
                keyCode: UInt32(event.keyCode),
                modifiers: KeyNames.modifiers(from: event.modifierFlags)
            )
            guard candidate.isValidGlobalShortcut else {
                NSSound.beep()
                return nil
            }
            self.shortcut = candidate
            self.stopRecording()
            self.onChange?(candidate)
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if isRecording {
            isRecording = false
            Self.onRecordingChanged?(false)
        }
    }
}

struct ShortcutRecorderView: NSViewRepresentable {
    var shortcut: Shortcut?
    var onChange: (Shortcut) -> Void

    func makeNSView(context: Context) -> ShortcutRecorderButton {
        let button = ShortcutRecorderButton(frame: .zero)
        button.shortcut = shortcut
        button.onChange = onChange
        return button
    }

    func updateNSView(_ nsView: ShortcutRecorderButton, context: Context) {
        if nsView.shortcut != shortcut { nsView.shortcut = shortcut }
        nsView.onChange = onChange
    }
}
