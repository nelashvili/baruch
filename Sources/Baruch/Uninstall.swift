import AppKit
import BaruchKit
import BaruchUI

/// Removes Baruch with everything it keeps. macOS tells an app nothing when it is dragged to the Trash, so this has to be asked for.
@MainActor enum Uninstall {
    static var isOffered: Bool { !AutomatedRun.isRequested && isOffered(id: Bundle.main.bundleIdentifier, isPublished: Updater.shared.current != nil) }
    /// Local builds, and copies with another ID, use the same folder as the published app and must not empty it.
    nonisolated static func isOffered(id: String?, isPublished: Bool) -> Bool { isPublished && id == "com.elashvili.baruch" }
    private(set) static var isWanted = false

    static func ask() {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = String(localized: "Uninstall \(productName) and delete everything it saved?")
        let app = Bundle.main.bundleURL, files = FileManager.default
        let goes = files.isWritableFile(atPath: app.path) && files.isWritableFile(atPath: app.deletingLastPathComponent().path)
        alert.informativeText = String(localized: "This deletes all your calls with their transcripts and notes, your voice, the settings and the Hebrew model from this Mac. You can't get them back. Calls you deleted earlier stay in the Trash until you empty it.")
            + "\n\n" + (goes ? String(localized: "\(productName) itself goes to the Trash.") : String(localized: "\(productName) can't move itself to the Trash from where it is, so delete the app yourself afterwards."))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Uninstall and Delete")).hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        isWanted = true
        CleanExit.onMain {
            NSApplication.shared.terminate(nil)
            // Only reached if something kept Baruch open, such as a question in its window.
            isWanted = false
            let alert = NSAlert()
            alert.messageText = String(localized: "\(productName) wasn't uninstalled")
            alert.informativeText = String(localized: "Something in its window is still open. Close that, then try again. Nothing was deleted.")
            alert.runModal()
        }
    }

    /// As the last thing before Baruch ends, when nothing writes any more.
    static func finish() {
        guard isWanted, isOffered, let id = Bundle.main.bundleIdentifier else { return }
        let left = remove(folders(id: id, library: .libraryDirectory, temporary: FileManager.default.temporaryDirectory))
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

    /// Only what is Baruch's alone. The model that tells voices apart is in a folder that other apps may use too, and says nothing about the user.
    nonisolated static func folders(id: String, library: URL, temporary: URL) -> [URL] {
        [library.appending(path: "Application Support/Baruch"), library.appending(path: "Caches/\(id)"), library.appending(path: "HTTPStorages/\(id)"),
         library.appending(path: "HTTPStorages/\(id).binarycookies"), library.appending(path: "Saved Application State/\(id).savedState")]
            + ["BaruchClaude", "BaruchCopilot", "BaruchEarlierCalls"].map { temporary.appending(path: $0) }
    }

    /// Gives those that are still there.
    @discardableResult nonisolated static func remove(_ folders: [URL]) -> [URL] {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        return folders.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}
