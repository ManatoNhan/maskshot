import Foundation
import UniformTypeIdentifiers

public enum OutputFormat: String, CaseIterable, Codable, Sendable {
    case png
    case jpeg

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        }
    }

    public var contentType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        }
    }

    public var displayName: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        }
    }
}

/// 保存先の決め方。
public enum SaveMode: String, CaseIterable, Codable, Sendable {
    /// 毎回保存ダイアログで選ぶ
    case ask
    /// 既定フォルダに自動保存
    case defaultFolder

    public var displayName: String {
        switch self {
        case .ask: return "毎回選択"
        case .defaultFolder: return "既定フォルダに自動保存"
        }
    }
}

/// 確定時の既定動作。
public enum PostAction: String, CaseIterable, Codable, Sendable {
    case copyOnly
    case saveOnly
    case copyAndSave

    public var displayName: String {
        switch self {
        case .copyOnly: return "コピーのみ"
        case .saveOnly: return "保存のみ"
        case .copyAndSave: return "コピー＋保存"
        }
    }

    public var copies: Bool { self != .saveOnly }
    public var saves: Bool { self != .copyOnly }
}
