import AppKit

// メニューバー常駐アプリ（Info.plist の LSUIElement で Dock には出さない）
let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
