import AppKit
import ApplicationServices
import CoreGraphics

/// 画面収録の許可の確認と案内。
enum PermissionGuide {
    static var hasScreenCaptureAccess: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// スクロールの操作を送れるか（アクセシビリティの許可）。
    /// CGPreflightPostEventAccess は起動中に設定でオンにしても変わらないことがあるので、すぐ反映される AXIsProcessTrusted も見る
    static var canPostEvents: Bool { CGPreflightPostEventAccess() || AXIsProcessTrusted() }

    enum PostEventsAnswer { case manual, cancel }

    /// 同じアプリを開き直す。許可を設定した後、起動中のままでは反映されないとき用
    static func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        // 終了を待ってから開く。パスは引数で渡し、文字列に埋め込まない
        task.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"",
                          "sh", "\(ProcessInfo.processInfo.processIdentifier)", path]
        try? task.run()
        NSApp.terminate(nil)
    }

    static func askForPostEvents() -> PostEventsAnswer {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "自動でスクロールするには、アクセシビリティの許可が必要です"
        alert.informativeText = """
        選んだ範囲にスクロールの操作を送るためだけに使います。「プライバシーとセキュリティ」→「アクセシビリティ」（「デバイスの制御とデータへのアクセス」と表示されることもあります）で MaskShot をオンにしてください。

        すでにオンにしている場合は、MaskShot を再起動すると使えるようになります。

        許可しなくても、自分でスクロールする方法なら撮影できます。
        """
        alert.addButton(withTitle: "自分でスクロールする")
        alert.addButton(withTitle: "システム設定を開く")
        alert.addButton(withTitle: "MaskShot を再起動")
        alert.addButton(withTitle: "取り消す")
        let answer = alert.runModal()
        if answer == .alertThirdButtonReturn {
            relaunch()
            return .cancel
        }
        NSApp.hide(nil) // 撮影する相手のアプリを前面に戻す
        if answer == .alertSecondButtonReturn {
            _ = CGRequestPostEventAccess() // 一覧に MaskShot を載せる
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
        return answer == .alertFirstButtonReturn ? .manual : .cancel
    }

    static func showGuide() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "画面収録の許可が必要です"
        alert.informativeText = """
        スクリーンショットを撮るために「画面収録」の許可を使います。撮影した画像と文字はこの Mac の中だけで処理し、外部には送りません。

        「システム設定を開く」を押し、「プライバシーとセキュリティ」→「画面収録」で MaskShot をオンにしてください。オンにした後は、MaskShot を再起動する必要があります。
        """
        alert.addButton(withTitle: "システム設定を開く")
        alert.addButton(withTitle: "あとで")
        if alert.runModal() == .alertFirstButtonReturn {
            // 一覧に MaskShot を載せるために一度要求してから、設定画面を開く
            _ = CGRequestScreenCaptureAccess()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
