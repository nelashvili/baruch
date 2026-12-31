import BaruchCore
import BaruchNotes
import BaruchUI
import Foundation

// What `Usage` can name on the Mac. Android's are in Usage.kt.

/// The meeting apps that are told apart. Any other is only "other".
enum UsageApp: String, UsageName {
    case zoom, teams, slack, webex, faceTime = "facetime", whatsApp = "whatsapp", browser, other, microphone

    init(_ id: String) {
        let known: [(String, UsageApp)] = [("us.zoom.", .zoom), ("com.microsoft.teams", .teams), ("com.tinyspeck.slack", .slack), ("com.cisco.webex", .webex),
                                           ("Cisco-Systems.Spark", .webex), ("com.apple.FaceTime", .faceTime), ("net.whatsapp.", .whatsApp)]
        self = known.first { id.hasPrefix($0.0) }?.1 ?? (MeetingAppFinder.isBrowser(id) ? .browser : .other)
    }
}

package enum UsageSetting: String, UsageName {
    case provider, proactive, looksThingsUp = "looks_things_up", searchesWeb = "searches_web", translatesWithAI = "translates_with_ai"
    case hidesFromSharing = "hides_from_sharing", updatesAutomatically = "updates_automatically", asksWhenCallBegins = "asks_when_call_begins"
}

enum UsageAction: String, UsageName { case copy, email, export, delete, retry }

extension AssistantProvider: UsageName {}
extension LanguageSetting: UsageName {}
extension UsageName { package var usage: UsageValue { .name(self) } }

extension TranscriberError: UsageCoded {
    package var usageCode: UsageCode {
        switch reason {
        case .unsupportedFormat: .unsupportedFormat
        case .appleUnavailable: .appleSpeechUnavailable
        case .wordsLost: .wordsLost
        case .hebrewFellBack: .hebrewFellBack
        case .whisperMissing: .whisperMissing
        case .whisperNotStarted: .whisperNotStarted
        case .whisperStopped: .whisperStopped
        case .clipFailed: .whisperClipFailed
        case .noPort: .noPort
        case .modelNotDownloaded: .modelNotDownloaded
        case .modelDamaged: .modelDamaged
        case .noSpace: .modelNotDownloaded
        }
    }
}
