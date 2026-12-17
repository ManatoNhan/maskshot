import Foundation

/// 撮影の種類。
public enum CaptureMode: String, CaseIterable, Codable, Sendable {
    case area
    case window
    case fullScreen
    case scroll
    /// 前回選んだ範囲を、選び直さずにそのまま撮る（初回は範囲を選ぶ）
    case sameArea

    public var displayName: String {
        switch self {
        case .area: return "範囲を撮影"
        case .window: return "ウィンドウを撮影"
        case .fullScreen: return "全画面を撮影"
        case .scroll: return "スクロール撮影"
        case .sameArea: return "前回の範囲で撮影"
        }
    }

    /// `/usr/sbin/screencapture` に渡す引数（出力先パスは含まない）。スクロール撮影と前回の範囲での撮影は、ここでは決まらないので nil。
    /// -x: シャッター音なし / -i: 範囲選択 / -w: ウィンドウ選択 / -m: メインディスプレイ全体
    public var screencaptureArguments: [String]? {
        switch self {
        case .area: return ["-x", "-i"]
        case .window: return ["-x", "-w"]
        case .fullScreen: return ["-x", "-m"]
        case .scroll, .sameArea: return nil
        }
    }
}
