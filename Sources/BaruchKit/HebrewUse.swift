import Carbon
import Foundation

/// Whether the user is likely to have calls in Hebrew. Everyone else shouldn't be asked to download a model for it.
enum HebrewUse {
    static var isLikely: Bool { isLikely(keyboards: keyboards, preferred: Locale.preferredLanguages) }

    static var hasKeyboard: Bool { hasHebrew(keyboards) }

    /// `keyboards` has the languages of each keyboard that is turned on, the one it is made for first.
    static func isLikely(keyboards: [[String]], preferred: [String]) -> Bool { hasHebrew(keyboards) || preferred.contains(where: isHebrew) }

    /// Only the first language counts: others are those the keyboard can also write.
    static func hasHebrew(_ keyboards: [[String]]) -> Bool { keyboards.contains { $0.first.map(isHebrew) ?? false } }

    /// "iw" is an old code for it.
    private static func isHebrew(_ language: String) -> Bool { ["he", "iw"].contains(Locale.Language(identifier: language).languageCode?.identifier) }

    /// Those in the user's input menu, not all that macOS has.
    private static var keyboards: [[String]] {
        let filter = [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource] as CFDictionary
        guard let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else { return [] }
        return sources.map { source in
            guard let languages = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return [] }
            return Unmanaged<CFArray>.fromOpaque(languages).takeUnretainedValue() as? [String] ?? []
        }
    }
}
