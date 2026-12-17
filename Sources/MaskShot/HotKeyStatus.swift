import Combine
import MaskShotCore

/// ショートカットの登録に失敗したもの（他のアプリと重複など）
final class HotKeyStatus: ObservableObject {
    static let shared = HotKeyStatus()
    @Published var failedModes: Set<CaptureMode> = []
}
