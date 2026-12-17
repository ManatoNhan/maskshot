import Combine
import ServiceManagement

/// ログイン時に起動する設定。状態は macOS が持っているので、アプリ側には保存しない
final class LoginItem: ObservableObject {
    static let shared = LoginItem()

    @Published private(set) var status = SMAppService.mainApp.status
    @Published private(set) var failed = false

    var isOn: Bool { status == .enabled || status == .requiresApproval }

    func refresh() { status = SMAppService.mainApp.status }

    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            failed = false
        } catch {
            failed = true
            Log.app.error("ログイン時の起動を変更できませんでした")
        }
        refresh()
    }
}
