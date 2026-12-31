import BaruchBlood
import BaruchNotes
import Foundation

// What Baruch can say about how it is used. Every kind of event and value is in this file, and docs/details.md lists them all.

/// A name from a list in the code.
package protocol UsageName: RawRepresentable, CaseIterable, Sendable where RawValue == String {}

/// A number, yes or no, or a name from a list in the code. There is no way to make one from other text, so nothing that was
/// said, written or read can end up in it. Keep it that way.
public struct UsageValue: Equatable, Sendable {
    package enum Kind: Equatable, Sendable { case flag(Bool), number(Int), name(String) }
    package let kind: Kind
    private init(_ kind: Kind) { self.kind = kind }

    package static func flag(_ value: Bool) -> UsageValue { .init(.flag(value)) }
    package static func number(_ value: Int) -> UsageValue { .init(.number(value)) }
    package static func name(_ value: some UsageName) -> UsageValue { .init(.name(value.rawValue)) }
    /// For anything the user did or has: the exact number could help tell a call or a person from others.
    package static func rough(_ count: Int) -> UsageValue { .name(UsageAmount(count)) }
}

/// How many, roughly.
enum UsageAmount: String, UsageName {
    case none = "0", few = "1_to_5", some = "6_to_20", many = "over_20"
    init(_ count: Int) { self = .init(.amount(count)) }
}

/// A number that is told as one of a few steps, in the order of `Measure` in exports_usage.blood.
enum UsageMeasure { case amount(Int), requests(Int), tokens(Int), length(TimeInterval) }

extension UsageName {
    /// The step it is in. They are in usage.blood.
    init(_ measure: UsageMeasure) {
        self = CoreFunction.usageStep.ask {
            switch measure {
            case .amount(let count): $0.put(count: 0); $0.put(count)
            case .requests(let count): $0.put(count: 1); $0.put(count)
            case .tokens(let count): $0.put(count: 2); $0.put(count)
            case .length(let seconds): $0.put(count: 3); $0.put(seconds)
            }
        } read: {
            _ = try $0.count()
            return try $0.name(of: Self.self)
        } orSwift: { Self.allCases[Self.allCases.index(Self.allCases.startIndex, offsetBy: UsageInSwift.step(measure))] }
    }
}

extension Unpacker {
    /// The core knows the names of a list only by their place, so no other text can come of it.
    mutating func name<Name: UsageName>(of _: Name.Type) throws -> Name {
        let place = try count(), all = Array(Name.allCases)
        guard all.indices.contains(place) else { throw CoreError.unreadable }
        return all[place]
    }
}

extension Packer {
    fileprivate mutating func put<Name: UsageName & Equatable>(_ name: Name) { put(count: Array(Name.allCases).firstIndex(of: name)!) }

    fileprivate mutating func put(_ problem: Usage.Problem) {
        put(problem.area)
        put(problem.code)
        put(problem.system)
        put(problem.limit) { $0.put($1) }
    }
}

public struct UsageEvent: Equatable, Sendable {
    package enum Name: String, UsageName {
        case appOpened = "app_opened", endedBadly = "ended_badly"
        case hebrewOffer = "hebrew_offer", hebrewDownload = "hebrew_download"
        case settingChanged = "setting_changed", update
        case callStarted = "call_started", callEnded = "call_ended", notesWritten = "notes_written"
        case reportUsed = "report_used", pastCallOpened = "past_call_opened", searchUsed = "search_used"
        case error
    }

    package enum Key: String, UsageName {
        case isFirst = "first_time", savedCalls = "saved_calls", hebrewKeyboard = "hebrew_keyboard", hebrewModel = "hebrew_model"
        case mayRecordApps = "may_record_apps", mayUseMicrophone = "may_use_microphone"
        case provider, signedIn = "signed_in"
        case step, minutes, setting, isOn = "on", duringCall = "during_call"
        case app, language, secondsToStart = "seconds_to_start"
        case proactive, looksThingsUp = "looks_things_up", searchesWeb = "searches_web", translatesWithAI = "translates_with_ai"
        case hasNames = "has_names", hasBackground = "has_background", files
        case ended, length, isKept = "kept", fellBehind = "fell_behind"
        case answersSuggested = "answers_suggested", answersAsked = "answers_asked", answersFailed = "answers_failed"
        case accountLookups = "lookups_accounts", webLookups = "lookups_web", fileLookups = "lookups_files", lookupsFound = "lookups_found", lookupsFailed = "lookups_failed"
        case isTranslated = "translated", problems
        case requests, tokens, topics
        case seconds, isRetry = "retry"
        case action
        case area, code, goesOn = "goes_on", system, systemCode = "system_code"
        case limit, limitPhrase = "limit_phrase", isLimitFlagged = "limit_flagged", knowsReset = "knows_reset"
    }

    package let name: Name
    package let values: [Key: UsageValue]
}

package enum UsageStep: String, UsageName { case shown, dismissed, started, finished, cancelled, failed, found, installed }

package enum UsageArea: String, UsageName {
    case start, sound, speech, hebrewDownload = "hebrew_download", files, saving, update
    // The AI, by what it was doing.
    case account, notes, liveNotes = "live_notes", answer, lookup, translation, names, briefing

    init(_ job: RequestJob) {
        self = switch job {
        case .notes: .liveNotes
        case .finalNotes: .notes
        case .names: .names
        case .briefing: .briefing
        case .translation: .translation
        case .answer, .hints: .answer
        case .lookupChoice, .topicCheck, .lookup, .topic: .lookup
        case .jargon, .other: .account
        }
    }
}

/// Every failure Baruch knows. The words shown for one can hold names, paths or what an AI wrote, so only this is ever reported.
package enum UsageCode: String, UsageName {
    case noRecordingPermission = "no_recording_permission", noMicrophonePermission = "no_microphone_permission"
    case noMicrophone = "no_microphone", microphoneNotStarted = "microphone_not_started", noDisplay = "no_display"
    case appNotRunning = "app_not_running", appQuit = "app_quit", noSound = "no_sound"
    case unsupportedFormat = "unsupported_format", appleSpeechUnavailable = "apple_speech_unavailable", wordsLost = "words_lost"
    case whisperMissing = "whisper_missing", whisperNotStarted = "whisper_not_started", whisperStopped = "whisper_stopped"
    case whisperClipFailed = "whisper_clip_failed", noPort = "no_port", hebrewFellBack = "hebrew_fell_back"
    case modelNotDownloaded = "model_not_downloaded", modelDamaged = "model_damaged"
    case notInstalled = "not_installed", notSignedIn = "not_signed_in", usageLimit = "usage_limit", timedOut = "timed_out"
    case unavailable, wrongFormat = "wrong_format"
    case noAnswer = "no_answer", commandNotStarted = "command_not_started", loginNotRead = "login_not_read"
    case toolsNotLimited = "tools_not_limited", hooksOff = "hooks_off", toolsNotListed = "tools_not_listed", notKeptApart = "not_kept_apart"
    case noConnection = "no_connection", overloaded, serverError = "server_error", requestRefused = "request_refused", tooLong = "too_long", noModel = "no_model"
    case missing, unreadable, folder, unsupported, tooBig = "too_big", noText = "no_text", scanned, locked, keys, tooMany = "too_many"
    case callNotSaved = "call_not_saved", callsNotRead = "calls_not_read", callNotDeleted = "call_not_deleted", exportFailed = "export_failed"
    case damaged, notGenuine = "not_genuine", wrongVersion = "wrong_version", needsNewerMacOS = "needs_newer_macos", notReplaced = "not_replaced"
    /// macOS said so. `system` and `system_code` tell what.
    case system
    case other
    /// Only on the phone.
    case keyRefused = "key_refused"
}

/// An error that knows its code.
package protocol UsageCoded { var usageCode: UsageCode { get } }

/// The parts of macOS whose error numbers mean something. Any other is "other", without its number.
enum UsageSystem: String, UsageName {
    case screenCapture = "screen_capture", audioVideo = "audio_video", speech, network, files, posix, status

    init?(domain: String) {
        switch domain {
        case "com.apple.ScreenCaptureKit.SCStreamErrorDomain": self = .screenCapture
        case "AVFoundationErrorDomain": self = .audioVideo
        case "SFSpeechErrorDomain": self = .speech
        case NSURLErrorDomain: self = .network
        case NSCocoaErrorDomain: self = .files
        case NSPOSIXErrorDomain: self = .posix
        case NSOSStatusErrorDomain: self = .status
        default: return nil
        }
    }
}

/// The question whether Baruch may send how it is used. It is open until the user answers, here or in Settings.
package struct UsageQuestion {
    let isOpen: @MainActor () -> Bool
    let answer: @MainActor (Bool) -> Void
    let details: URL
    package init(details: URL, isOpen: @escaping @MainActor () -> Bool, answer: @escaping @MainActor (Bool) -> Void) {
        (self.details, self.isOpen, self.answer) = (details, isOpen, answer)
    }
}

/// Where BaruchKit tells what happened. It goes nowhere unless the app sets `report`: Baruch does, an app that shows Baruch
/// need not.
@MainActor public enum Usage {
    public static var report: (UsageEvent) -> Void = { _ in }
    /// Of the call going on, or the next one.
    package static var provider: UsageValue?
    /// What went wrong in the current call, each told once: some failures come back every second.
    private static var told: [Problem] = []

    /// What tells failures apart. `system` is the error number of a part of the system, and `limit` which limit was reached.
    struct Problem {
        var area: UsageArea, code: UsageCode, system: Int?, limit: UsageLimit.Kind?
    }
    package static var problemCount: Int { told.count }

    package static func tell(_ name: UsageEvent.Name, _ values: [UsageEvent.Key: UsageValue] = [:]) { report(UsageEvent(name: name, values: values)) }

    /// Before each call, so what failed in the last one counts again.
    package static func forgetProblems() { told = [] }

    /// `goesOn` is whether what the user was doing carried on. Giving something up is not a failure.
    package static func problem(_ area: UsageArea, _ error: any Error, goesOn: Bool = true) {
        if error is CancellationError || error is AssistantPaused || (error as? URLError)?.code == .cancelled { return }
        if case ClaudeError.usageLimit(let reset, let limit) = error { return usageLimit(area, limit ?? .init(), knowsReset: reset != nil, goesOn: goesOn) }
        if let coded = error as? any UsageCoded { return problem(area, coded.usageCode, goesOn: goesOn) }
        let error = error as NSError
        guard let system = UsageSystem(domain: error.domain) else { return problem(area, .other, goesOn: goesOn) }
        problem(area, .system, goesOn: goesOn, number: error.code, more: [.system: .name(system), .systemCode: .number(error.code)])
    }

    /// Which one and what gave it away, so that a failure taken for a limit can be told from a real one. Never the words or the time.
    /// The same limit is met by everything that asks, so it is told once for each call and not for each area.
    private static func usageLimit(_ area: UsageArea, _ limit: UsageLimit, knowsReset: Bool, goesOn: Bool) {
        problem(area, .usageLimit, goesOn: goesOn, limit: limit.kind, more: [.limit: .name(limit.kind), .limitPhrase: .name(limit.phrase), .isLimitFlagged: .flag(limit.isFlagged), .knowsReset: .flag(knowsReset)])
    }

    package static func problem(_ area: UsageArea, _ code: UsageCode, goesOn: Bool = true) { problem(area, code, goesOn: goesOn, more: [:]) }

    private static func problem(_ area: UsageArea, _ code: UsageCode, goesOn: Bool, number: Int? = nil, limit: UsageLimit.Kind? = nil, more: [UsageEvent.Key: UsageValue]) {
        let new = Problem(area: area, code: code, system: number, limit: limit), before = told
        let answer: Bool? = CoreFunction.usageProblem.ask {
            $0.put(before) { $0.put($1) }
            $0.put(new)
        } read: { try $0.optional { try $0.bool() } } orSwift: { UsageInSwift.tells(new, after: before) }
        guard let namesAI = answer else { return }
        told.append(new)
        var values = more
        (values[.area], values[.code], values[.goesOn]) = (.name(area), .name(code), .flag(goesOn))
        if namesAI { values[.provider] = provider }
        tell(.error, values)
    }
}

extension UsageLimit.Kind: UsageName {}
extension UsageLimit.Phrase: UsageName {}

extension ClaudeError: UsageCoded {
    package var usageCode: UsageCode {
        switch self {
        case .notInstalled: .notInstalled
        case .notLoggedIn: .notSignedIn
        case .keyRefused: .keyRefused
        case .usageLimit: .usageLimit
        case .timedOut: .timedOut
        case .unavailable: .unavailable
        // Never the words beside it.
        case .failed(_, let reason):
            switch reason {
            case .wrongFormat: .wrongFormat
            case .noAnswer: .noAnswer
            case .notStarted: .commandNotStarted
            case .loginNotRead: .loginNotRead
            case .toolsNotLimited: .toolsNotLimited
            case .hooksOff: .hooksOff
            case .toolsNotListed: .toolsNotListed
            case .notKeptApart: .notKeptApart
            case .noConnection: .noConnection
            case .overloaded: .overloaded
            case .serverError: .serverError
            case .requestRefused: .requestRefused
            case .tooLong: .tooLong
            case .noModel: .noModel
            case .other: .other
            }
        }
    }
}

extension CallFile.Failure: UsageCoded {
    package var usageCode: UsageCode {
        switch self {
        case .missing: .missing
        case .unreadable: .unreadable
        case .folder: .folder
        case .unsupported: .unsupported
        case .tooBig: .tooBig
        case .noText: .noText
        case .scanned: .scanned
        case .locked: .locked
        case .keys: .keys
        }
    }
}
