import Foundation
import os

// What the shared files get from the rest of BaruchKit on the Mac.

extension String {
    /// Baruch's own messages are only in English on Android.
    init(localized text: String) { self = text }
}

extension Logger {
    static func kit(_ category: String) -> Logger { Logger() }
}

// Only named by `FolderStore`'s defaults, which the phone doesn't use.
extension URL {
    public static var applicationSupportDirectory: URL { temporaryDirectory }
}

extension FileManager {
    public func trashItem(at url: URL, resultingItemURL: UnsafeMutablePointer<URL?>?) throws { throw CocoaError(.featureUnsupported) }
}
