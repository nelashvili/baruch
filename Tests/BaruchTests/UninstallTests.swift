@testable import Baruch
import Foundation
import Testing

struct UninstallTests {
    /// In a made-up library: what is Baruch's goes, and nothing beside it.
    @Test func onlyWhatIsBaruchsGoes() throws {
        let manager = FileManager.default, root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let mine = ["Library/Application Support/Baruch/Calls/1.json", "Library/Application Support/Baruch/my-voice.json", "Library/Caches/x.y/a", "Library/HTTPStorages/x.y/a", "Library/HTTPStorages/x.y.binarycookies", "Library/Saved Application State/x.y.savedState/a", "tmp/BaruchEarlierCalls/1/1.txt"]
        let others = ["Library/Application Support/FluidAudio/Models/a", "Library/Application Support/Baruch 2/a", "Library/Caches/x.y.z/a", "tmp/other/a"]
        for path in mine + others {
            let file = root.appending(path: path)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: file)
        }
        let left = Uninstall.remove(Uninstall.folders(id: "x.y", library: root.appending(path: "Library"), temporary: root.appending(path: "tmp")))
        #expect(left.isEmpty)
        #expect(!mine.contains { manager.fileExists(atPath: root.appending(path: $0).path) })
        #expect(others.allSatisfy { manager.fileExists(atPath: root.appending(path: $0).path) })
    }

    @Test func whatCouldntBeDeletedIsKnown() throws {
        let manager = FileManager.default, root = manager.temporaryDirectory.appending(path: UUID().uuidString), kept = root.appending(path: "kept")
        try manager.createDirectory(at: kept, withIntermediateDirectories: true)
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer {
            try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? manager.removeItem(at: root)
        }
        #expect(Uninstall.remove([kept, root.appending(path: "never there")]) == [kept])
    }

    /// Local builds have the ID of the published app, and use the same folder.
    @Test @MainActor func onlyThePublishedAppOffersIt() {
        #expect(!Uninstall.isOffered && !Uninstall.isWanted)
        #expect(Uninstall.isOffered(id: "com.elashvili.baruch", isPublished: true))
        #expect(!Uninstall.isOffered(id: "com.elashvili.baruch", isPublished: false) && !Uninstall.isOffered(id: "com.elashvili.baruch.trial", isPublished: true))
    }
}
