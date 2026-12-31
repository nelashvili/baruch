import BaruchCore
import Foundation

/// Two copies of Baruch, such as a local build and the published app, can be open with the same saved calls. This is how each knows that
/// another has a call going on or writes private notes.
struct OtherCopies: Sendable {
    /// Where the calls are, for all of them.
    let folder: URL
    private var calls: URL { folder.appending(path: "call.lock") }
    private var notes: URL { folder.appending(path: "notes.lock") }

    /// To be kept for as long as a call goes on here. Others may have one at the same time.
    func beginCall() -> FileLock? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Another only ever has it alone for the moment of looking.
        for _ in 0..<50 {
            if let lock = FileLock(calls, isShared: true) { return lock }
            usleep(1000)
        }
        return nil
    }
    /// To be kept while private notes are written here. Nil if another does that, or has a call.
    func beginNotes() -> FileLock? { hasCall ? nil : alone(notes) }

    /// Not to be asked during a call here, which would count too.
    var hasCall: Bool { alone(calls) == nil }
    var writesNotes: Bool { alone(notes) == nil }

    /// Tried a few times, because another copy may be looking just now.
    private func alone(_ file: URL) -> FileLock? {
        for _ in 0..<5 {
            if let lock = FileLock(file) { return lock }
            usleep(500)
        }
        return nil
    }
}
