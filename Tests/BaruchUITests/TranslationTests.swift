import Foundation
import SwiftUI
import Testing
@testable import BaruchUI

/// When there is something about translation to show.
@MainActor
struct TranslationTests {
    @Test func aFinishedCallHasATabForMoreThanAWordOrTwo() {
        func report(_ text: String, _ translation: String?) -> CallReport {
            var line = TranscriptLine(side: .them, time: .now, text: text)
            line.translation = translation
            return CallReport(id: UUID(), title: "Daily", appName: "Zoom", date: .now, duration: 60, state: .ready, transcript: [line])
        }
        #expect(report("We start on Monday.", "מתחילים ביום שני.").hasTranslation)
        #expect(!report("Oh yeah.", "אה כן.").hasTranslation && !report("We start on Monday.", nil).hasTranslation)
    }

    @Test func theSwitchForClaudeStaysWhileACallUsesIt() {
        var setup = CallSetup()
        setup.provider = .claude
        #expect(SettingsView(setup: .constant(setup)).offersClaudeTranslation)
        setup.provider = .codex
        #expect(!SettingsView(setup: .constant(setup)).offersClaudeTranslation)
        #expect(SettingsView(setup: .constant(setup), callUsesClaude: true).offersClaudeTranslation)
    }

    @Test func onlyClaudeCanGoWithoutGuardrailsAndNeverByItself() {
        var setup = CallSetup()
        #expect(!setup.isClaudeUnlocked)
        for provider in [AssistantProvider.claude, .codex, .agy, .copilot, .host] {
            setup.provider = provider
            #expect(SettingsView(setup: .constant(setup)).offersUnlocking == (provider == .claude))
            #expect(SettingsView(setup: .constant(setup)).offersWeb == (provider == .claude || provider == .agy))
            #expect(SettingsView(setup: .constant(setup), callUsesClaude: true).offersWeb)
        }
    }
}
