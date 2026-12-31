import SwiftUI
import Testing
@testable import BaruchUI

struct BrandTests {
    /// As WCAG measures it.
    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ hex: UInt32) -> Double {
            zip([16, 8, 0], [0.2126, 0.7152, 0.0722]).reduce(0) { sum, part in
                let c = Double(hex >> part.0 & 0xFF) / 255
                return sum + part.1 * (c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4))
            }
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test func wordsCanBeRead() {
        for button in [Theme.brandHex, Theme.brandPressedHex] {
            #expect(contrast(button.light, 0xFFFFFF) >= 4.5 && contrast(button.dark, 0xFFFFFF) >= 4.5)
        }
        for words in [Theme.brandTextHex, Theme.mutedHex] {
            for (light, dark) in [Theme.brandTintHex, Theme.brandWashHex, Theme.cardHex, Theme.windowHex] {
                #expect(contrast(words.light, light) >= 4.5 && contrast(words.dark, dark) >= 4.5)
            }
        }
    }

    @Test func aStoredChoiceCountsWhileItIsOffered() {
        #expect(AssistantProvider.allCases == [.claude, .codex, .agy, .copilot, .private])
        #expect(AssistantProvider.picked(stored: nil, useCodex: false) == .claude)
        #expect(AssistantProvider.picked(stored: "", useCodex: true) == .codex)
        #expect(AssistantProvider.picked(stored: "agy", useCodex: false) == .agy)
        #expect(AssistantProvider.picked(stored: "copilot", useCodex: true) == .copilot)
        #expect(AssistantProvider.picked(stored: "host", useCodex: false) == .claude)
        #expect(CallSetup().provider == .claude)
    }

    @Test func textWithoutWordsFollowsTheInterface() {
        #expect(CallTextDirection("", interface: .rightToLeft).layout == .rightToLeft)
        #expect(CallTextDirection("", in: .hebrew).layout == .leftToRight)
        #expect(CallTextDirection("Hello there", interface: .rightToLeft).layout == .leftToRight)
        #expect(CallTextDirection("Postgres זה בסדר").layout == .rightToLeft)
        #expect(!CallTextDirection("2.1%", interface: .rightToLeft).followsLayout)
    }
}
