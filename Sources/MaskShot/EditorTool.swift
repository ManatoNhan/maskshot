import AppKit
import MaskShotCore

enum EditorTool: Int, CaseIterable {
    case select, mask, text, arrow, frame, badge, crop

    var title: String {
        switch self {
        case .select: return "選択"
        case .mask: return "マスク"
        case .text: return "テキスト"
        case .arrow: return "矢印"
        case .frame: return "枠"
        case .badge: return "番号"
        case .crop: return "トリミング"
        }
    }

    var key: Character {
        switch self {
        case .select: return "v"
        case .mask: return "m"
        case .text: return "t"
        case .arrow: return "a"
        case .frame: return "r"
        case .badge: return "n"
        case .crop: return "c"
        }
    }

    var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .mask: return "rectangle.fill"
        case .text: return "textformat"
        case .arrow: return "arrow.up.right"
        case .frame: return "rectangle"
        case .badge: return "1.circle.fill"
        case .crop: return "crop"
        }
    }

    var cursor: NSCursor {
        switch self {
        case .select: return .arrow
        case .text: return .iBeam
        default: return .crosshair
        }
    }
}

/// 新しく作るレイヤーの見た目（サイズはピクセル）
struct EditorStyle {
    var maskColor: RGBAColor = .black
    var annotationColor: RGBAColor = .red
    var lineWidth: CGFloat
    var fontSize: CGFloat
    var textBackground: Bool = true
    var badgeRadius: CGFloat
    /// 次の番号を手動で指定したとき（nil なら色ごとの自動の連番）
    var badgeNumberOverride: Int?

    /// Retina の撮影では 1pt = 2px なので、ポイント指定からピクセルに直す
    init(pixelsPerPoint: CGFloat) {
        lineWidth = 4 * pixelsPerPoint
        fontSize = 18 * pixelsPerPoint
        badgeRadius = 13 * pixelsPerPoint
    }
}
