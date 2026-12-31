@testable import Baruch
import Foundation
import Testing

struct UninstallTests {
    /// In a made-up library: what is Baruch's goes, and nothing beside it.
    @Test(arguments: [false, true]) func onlyWhatIsBaruchsGoes(keepsCalls: Bool) throws {
        let manager = FileManager.default, root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let calls = ["Library/Application Support/Baruch/Calls/1.json", "Library/Application Support/Baruch/PrivateCalls/2.baruch-private.json", "Library/Application Support/Baruch/PrivateCalls/2.older-1.baruch-private.json"]
        let mine = ["Library/Application Support/Baruch/gemma-4-E4B-it-Q4_0.gguf", "Library/Application Support/Baruch/my-voice.json", "Library/Caches/x.y/a", "Library/HTTPStorages/x.y/a", "Library/HTTPStorages/x.y.binarycookies", "Library/Saved Application State/x.y.savedState/a", "tmp/BaruchEarlierCalls/1/1.txt"]
        let others = ["Library/Application Support/FluidAudio/Models/a", "Library/Application Support/Baruch 2/a", "Library/Caches/x.y.z/a", "tmp/other/a"]
        for path in calls + mine + others {
            let file = root.appending(path: path)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: file)
        }
        let left = Uninstall.remove(Uninstall.folders(id: "x.y", library: root.appending(path: "Library"), temporary: root.appending(path: "tmp"), keepsCalls: keepsCalls))
        #expect(left.isEmpty)
        #expect(!mine.contains { manager.fileExists(atPath: root.appending(path: $0).path) })
        #expect(calls.allSatisfy { manager.fileExists(atPath: root.appending(path: $0).path) == keepsCalls })
        #expect(others.allSatisfy { manager.fileExists(atPath: root.appending(path: $0).path) })
    }

    /// If it can't be known where the calls are, nothing beside them goes either. Without the calls to keep, all of it may.
    @Test func whatCantBeListedStaysWithTheCalls() throws {
        let manager = FileManager.default, root = manager.temporaryDirectory.appending(path: UUID().uuidString), own = root.appending(path: "Application Support/Baruch")
        try manager.createDirectory(at: own.appending(path: "Calls"), withIntermediateDirectories: true)
        try manager.setAttributes([.posixPermissions: 0o300], ofItemAtPath: own.path)
        defer {
            try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: own.path)
            try? manager.removeItem(at: root)
        }
        func goes(keepsCalls: Bool) -> [String] { Uninstall.folders(id: "x.y", library: root, temporary: root, keepsCalls: keepsCalls).map(\.path).filter { $0.hasPrefix(own.path) } }
        #expect(goes(keepsCalls: true).isEmpty && goes(keepsCalls: false) == [own.path])
    }

    /// It is never shown here. The box for the calls is empty until the user ticks it.
    @Test @MainActor func theQuestionSaysWhatGoes() {
        let question = Uninstall.question(privateModel: 4_590_807_392, appGoes: true)
        #expect(question.suppressionButton?.state == .off && question.buttons.first?.title == "Cancel" && Uninstall.keepsCalls)
        #expect(question.informativeText.contains("4.59 GB") && question.informativeText.contains("goes to the Trash"))
        #expect(!Uninstall.question(privateModel: 0, appGoes: false).informativeText.contains("private notes"))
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
