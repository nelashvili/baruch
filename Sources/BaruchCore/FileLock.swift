import Foundation

/// A lock that copies of Baruch take on a file they share. The system lets go of it when a copy ends, however that is, so none is ever
/// left behind. The file stays, and is empty.
package final class FileLock: Sendable {
    private let file: Int32
    private let closing: @Sendable (Int32) -> Void

    /// Nil only if another has it. Several can share it, while nobody has it alone. Where there can be no lock, such as on a full disk or in
    /// a folder that can't be written to, this is one that keeps nobody out: waiting would never end.
    /// `closing` is for tests.
    package init?(_ url: URL, isShared: Bool = false, closing: @escaping @Sendable (Int32) -> Void = { close($0) }) {
        self.closing = closing
        // Never passed on to a program that Baruch starts, which could outlive it.
        file = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        // Only `deinit` closes it, also after this returned nil. Closed twice, the number may be another thread's file by then.
        if file >= 0, flock(file, (isShared ? LOCK_SH : LOCK_EX) | LOCK_NB) != 0, errno == EWOULDBLOCK { return nil }
    }
    deinit { if file >= 0 { closing(file) } }
}
