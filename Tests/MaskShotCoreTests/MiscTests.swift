import Testing
@testable import MaskShotCore

@Suite struct MiscTests {
    @Test func screencaptureArguments() {
        #expect(CaptureMode.area.screencaptureArguments == ["-x", "-i"])
        #expect(CaptureMode.window.screencaptureArguments == ["-x", "-w"])
        #expect(CaptureMode.fullScreen.screencaptureArguments == ["-x", "-m"])
        #expect(CaptureMode.scroll.screencaptureArguments == nil)
    }

    @Test func defaultShortcutsAreOptionShift() {
        for mode in CaptureMode.allCases {
            let s = Shortcut.defaultShortcut(for: mode)
            #expect(s.modifiers == [.option, .shift])
            #expect(s.isValidGlobalShortcut)
        }
        #expect(!Shortcut(keyCode: 0x15, modifiers: [.shift]).isValidGlobalShortcut)
        #expect(Shortcut.Modifiers([.command, .shift, .option, .control]).symbols == "⌃⌥⇧⌘")
    }

    @Test func postActionFlags() {
        #expect(PostAction.copyAndSave.copies && PostAction.copyAndSave.saves)
        #expect(PostAction.copyOnly.copies && !PostAction.copyOnly.saves)
        #expect(!PostAction.saveOnly.copies && PostAction.saveOnly.saves)
    }
}
