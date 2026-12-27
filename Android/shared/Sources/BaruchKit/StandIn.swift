import BaruchCore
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

/// Android has no translator for Hebrew, so what Claude doesn't translate stays as it was said.
struct NoTranslator: Translating {
    func availability(from: Locale.Language, to: Locale.Language) async -> TranslationAvailability { .unsupported }
    func translate(_ text: String, from: Locale.Language, to: Locale.Language) async throws -> String { throw CocoaError(.featureUnsupported) }
}

extension LineTranslator {
    /// Only English and Hebrew are told apart in a call. English names and terms are common in Hebrew, so it doesn't take most of the letters.
    static func language(of text: String) -> CallLanguage? {
        let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
        guard !letters.isEmpty else { return nil }
        return letters.count { ("\u{5D0}"..."\u{5EA}").contains($0) } * 4 >= letters.count ? .hebrew : .english
    }
}
