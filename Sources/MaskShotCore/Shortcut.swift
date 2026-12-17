import Foundation

/// グローバルショートカット（Carbon のキーコードと修飾キー）。
public struct Shortcut: Codable, Equatable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }

        // Carbon (HIToolbox/Events.h) の値と同じ
        public static let command = Modifiers(rawValue: 0x0100)
        public static let shift = Modifiers(rawValue: 0x0200)
        public static let option = Modifiers(rawValue: 0x0800)
        public static let control = Modifiers(rawValue: 0x1000)

        /// macOS の表記順（⌃⌥⇧⌘）
        public var symbols: String {
            var s = ""
            if contains(.control) { s += "⌃" }
            if contains(.option) { s += "⌥" }
            if contains(.shift) { s += "⇧" }
            if contains(.command) { s += "⌘" }
            return s
        }
    }

    public var keyCode: UInt32
    public var modifiers: Modifiers

    public init(keyCode: UInt32, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    // kVK_ANSI_3 = 0x14, kVK_ANSI_4 = 0x15, kVK_ANSI_5 = 0x17, kVK_ANSI_6 = 0x16
    /// 初期値：macOS 標準（⌘⇧3/4/5）とぶつからない ⌥⇧ 系
    public static func defaultShortcut(for mode: CaptureMode) -> Shortcut {
        switch mode {
        case .area: return Shortcut(keyCode: 0x15, modifiers: [.option, .shift])
        case .window: return Shortcut(keyCode: 0x17, modifiers: [.option, .shift])
        case .fullScreen: return Shortcut(keyCode: 0x14, modifiers: [.option, .shift])
        case .scroll: return Shortcut(keyCode: 0x16, modifiers: [.option, .shift])
        case .sameArea: return Shortcut(keyCode: 0x1A, modifiers: [.option, .shift]) // 7
        }
    }

    /// 修飾キーが 1 つもないショートカットは誤爆するので登録させない。
    public var isValidGlobalShortcut: Bool {
        !modifiers.intersection([.command, .option, .control]).isEmpty
    }
}
