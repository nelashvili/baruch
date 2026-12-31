import AppKit
import BaruchKit
import BaruchUI

/// Removes Baruch with everything it keeps. macOS tells an app nothing when it is dragged to the Trash, so this has to be asked for.
@MainActor enum Uninstall {
    static var isOffered: Bool { !AutomatedRun.isRequested && isOffered(id: Bundle.main.bundleIdentifier, isPublished: Updater.shared.current != nil) }
    /// Local builds, and copies with another ID, use the same folder as the published app and must not empty it.
    nonisolated static func isOffered(id: String?, isPublished: Bool) -> Bool { isPublished && id == "com.elashvili.baruch" }
    private(set) static var isWanted = false
    /// Saved calls stay unless the user says otherwise.
    private(set) static var keepsCalls = true

    /// `privateModel` is the size of the downloaded one, or 0.
    static func ask(privateModel: Int64) {
        let app = Bundle.main.bundleURL, files = FileManager.default
        let goes = files.isWritableFile(atPath: app.path) && files.isWritableFile(atPath: app.deletingLastPathComponent().path)
        let alert = question(privateModel: privateModel, appGoes: goes)
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        keepsCalls = alert.suppressionButton?.state != .on
        isWanted = true
        CleanExit.onMain {
            NSApplication.shared.terminate(nil)
            // Only reached if something kept Baruch open, such as a question in its window.
            isWanted = false
            let alert = NSAlert()
            alert.messageText = String(localized: "\(productName) wasn't removed")
            alert.informativeText = String(localized: "Something in its window is still open. Close that, then try again. Nothing was deleted.")
            alert.runModal()
        }
    }

    /// Says what goes, and has a box for the saved calls that is empty at first.
    static func question(privateModel: Int64, appGoes: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = String(localized: "Remove \(productName) from this Mac?")
        let model = privateModel > 0 ? String(localized: "the model for private notes (\(privateModel.formatted(.byteCount(style: .file)))), ") : ""
        alert.informativeText = String(localized: "This deletes \(model)the Hebrew model, your voice and the settings. You can't get them back.")
            + "\n\n" + String(localized: "Your saved calls stay in \(savedCalls), unless you tick the box. Then they are deleted for good, with their transcripts and notes. Calls you deleted earlier stay in the Trash until you empty it.")
            + "\n\n" + (appGoes ? String(localized: "\(productName) itself goes to the Trash.") : String(localized: "\(productName) can't move itself to the Trash from where it is, so delete the app yourself afterwards."))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = String(localized: "Also delete my saved calls")
        alert.suppressionButton?.state = .off
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Remove \(productName)")).hasDestructiveAction = true
        return alert
    }
    private static let savedCalls = "~/Library/Application Support/Baruch"

    /// As the last thing before Baruch ends, when nothing writes any more.
    static func finish() {
        guard isWanted, isOffered, let id = Bundle.main.bundleIdentifier else { return }
        AgentConnections.disconnectAll()
        let left = remove(folders(id: id, library: .libraryDirectory, temporary: FileManager.default.temporaryDirectory, keepsCalls: keepsCalls))
        if !left.isEmpty {
            let alert = NSAlert()
            alert.messageText = String(localized: "Some of what \(productName) saved couldn't be deleted")
            alert.informativeText = String(localized: "Delete it yourself in Finder:") + "\n" + left.map(\.path).joined(separator: "\n")
            alert.runModal()
        }
        try? FileManager.default.trashItem(at: Bundle.main.bundleURL, resultingItemURL: nil)
        // macOS writes the settings of an app once more as it ends, so they go after that.
        let last = Process()
        last.executableURL = URL(filePath: "/bin/sh")
        last.arguments = ["-c", #"while kill -0 "$0" 2>/dev/null; do sleep 0.1; done; for id in "$@"; do /usr/bin/defaults delete "$id" 2>/dev/null; done"#,
                          String(ProcessInfo.processInfo.processIdentifier), id, EarlierSettings.earlierID]
        try? last.run()
    }

    nonisolated private static let callFolders: Set = ["Calls", "PrivateCalls"]

    /// Only what is Baruch's alone. The model that tells voices apart is in a folder that other apps may use too, and says nothing about the user.
    /// With `keepsCalls`, the folders of the saved calls stay, and everything beside them goes. If it can't be known what is there, all of it stays.
    nonisolated static func folders(id: String, library: URL, temporary: URL, keepsCalls: Bool) -> [URL] {
        let own = library.appending(path: "Application Support/Baruch")
        let inside = keepsCalls ? (try? FileManager.default.contentsOfDirectory(at: own, includingPropertiesForKeys: nil)) ?? [] : [own]
        return inside.filter { !keepsCalls || !callFolders.contains($0.lastPathComponent) }
            + [library.appending(path: "Caches/\(id)"), library.appending(path: "HTTPStorages/\(id)"),
         library.appending(path: "HTTPStorages/\(id).binarycookies"), library.appending(path: "Saved Application State/\(id).savedState")]
            + ["BaruchClaude", "BaruchCopilot", "BaruchEarlierCalls"].map { temporary.appending(path: $0) }
    }

    /// Gives those that are still there.
    @discardableResult nonisolated static func remove(_ folders: [URL]) -> [URL] {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        return folders.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}
