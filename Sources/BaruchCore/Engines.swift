import Foundation
import Synchronization

/// Where the files of the optional models are. The app sets this once, before any call.
public enum Engines {
    struct Files: Sendable {
        var modelFolder = URL.applicationSupportDirectory.appending(path: "Baruch")
        /// Nil for Homebrew's.
        var whisperServer: URL?
        /// Nil for Homebrew's.
        var llamaServer: URL?
    }

    private static let current = Mutex(Files())
    static var files: Files {
        get { current.withLock { $0 } }
        set { current.withLock { $0 = newValue } }
    }

    /// `modelFolder` keeps the models. With a `whisperServer` or `llamaServer`, only that one is used, never one the user installed.
    public static func configure(modelFolder: URL, whisperServer: URL?, llamaServer: URL? = nil) {
        files = Files(modelFolder: modelFolder, whisperServer: whisperServer, llamaServer: llamaServer)
    }
}
