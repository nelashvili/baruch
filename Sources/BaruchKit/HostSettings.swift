import BaruchUI
import Foundation
import os

/// Where Baruch keeps what isn't a call.
enum HostSettings {
    /// Where the user's choices are remembered, under keys such as "provider" and "language".
    static var defaults: UserDefaults { .standard }
    /// The numbers that describe the user's voice. See `MyVoice`.
    static let myVoiceFile = URL.applicationSupportDirectory.appending(path: "Baruch/my-voice.json")
}

/// The name in every sentence that says who is listening.
package var productName: String { Brand.name }

extension Logger {
    static func kit(_ category: String) -> Logger { Logger(subsystem: "com.elashvili.baruch", category: category) }
}
