import Foundation
import Testing
@testable import MaskShotCore

@Suite struct FileNameTemplateTests {
    let utc = TimeZone(identifier: "UTC")!
    var date: Date {
        var c = DateComponents()
        (c.year, c.month, c.day, c.hour, c.minute, c.second) = (2026, 12, 8, 8, 33, 20)
        c.timeZone = utc
        return Calendar(identifier: .gregorian).date(from: c)!
    }

    @Test func defaultPattern() {
        let t = FileNameTemplate(FileNameTemplate.defaultPattern)
        #expect(t.fileName(for: date, format: .png, timeZone: utc) == "20261208-083320.png")
        #expect(t.fileName(for: date, format: .jpeg, timeZone: utc) == "20261208-083320.jpg")
    }

    @Test func emptyFallsBackToDefault() {
        #expect(FileNameTemplate("   ").pattern == FileNameTemplate.defaultPattern)
    }

    @Test func quotedLiteralAndSanitize() {
        #expect(FileNameTemplate("'shot'-yyyy").baseName(for: date, timeZone: utc) == "shot-2026")
        #expect(FileNameTemplate("yyyy/MM/dd HH:mm").baseName(for: date, timeZone: utc) == "2026-12-08 08-33")
        #expect(FileNameTemplate("'.hidden'").baseName(for: date, timeZone: utc) == "hidden")
    }

    @Test func uniqueURL() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(FileNameTemplate.uniqueURL(in: dir, fileName: "a.png").lastPathComponent == "a.png")
        try Data().write(to: dir.appendingPathComponent("a.png"))
        #expect(FileNameTemplate.uniqueURL(in: dir, fileName: "a.png").lastPathComponent == "a-2.png")
        try Data().write(to: dir.appendingPathComponent("a-2.png"))
        #expect(FileNameTemplate.uniqueURL(in: dir, fileName: "a.png").lastPathComponent == "a-3.png")
    }
}
