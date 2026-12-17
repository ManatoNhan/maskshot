import Foundation
import Testing
@testable import MaskShotCore

@Suite struct TempCaptureStoreTests {
    func makeStore() -> (TempCaptureStore, URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (TempCaptureStore(baseDirectory: base, folderName: "caps"), base)
    }

    @Test func makeRemoveAndSweep() throws {
        let (store, base) = makeStore()
        defer { try? FileManager.default.removeItem(at: base) }

        let a = try store.makeCaptureURL()
        let b = try store.makeCaptureURL()
        #expect(a != b)
        #expect(a.deletingLastPathComponent().path == store.directory.path)
        let perms = try FileManager.default.attributesOfItem(atPath: store.directory.path)[.posixPermissions] as? Int
        #expect(perms == 0o700)

        try Data([1]).write(to: a)
        try Data([2]).write(to: b)
        #expect(store.remove(a))
        #expect(!FileManager.default.fileExists(atPath: a.path))
        #expect(store.remainingFiles().count == 1)

        #expect(store.sweep() == 1)
        #expect(store.remainingFiles().isEmpty)
    }

    @Test func refusesToRemoveOutsideFiles() throws {
        let (store, base) = makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        _ = try store.makeCaptureURL()
        let outside = base.appendingPathComponent("keep.png")
        try Data([1]).write(to: outside)
        #expect(!store.remove(outside))
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test func defaultLocationIsTemporaryDirectory() {
        let store = TempCaptureStore()
        #expect(store.directory.path.hasPrefix(NSTemporaryDirectory().trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty ? "/" : URL(fileURLWithPath: NSTemporaryDirectory()).path))
    }
}
