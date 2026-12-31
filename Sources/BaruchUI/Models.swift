import AppKit
import Foundation

// Plain values the app fills in. Nothing here knows about audio, the CLI or storage.

public enum Side: Sendable { case me, them }

public enum SpokenLanguage: String, CaseIterable, Identifiable, Sendable {
    case english, hebrew
    public var id: Self { self }
    public var label: String { self == .english ? String(localized: "English") : String(localized: "Hebrew") }
}

public enum LanguageSetting: String, CaseIterable, Identifiable, Sendable {
    case automatic, english, hebrew
    public var id: Self { self }
    public var label: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .english: String(localized: "English")
        case .hebrew: String(localized: "Hebrew")
        }
    }
}

public struct TranscriptLine: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var side: Side
    public var time: Date
    public var text: String
    /// False while the words may still change.
    public var isFinal: Bool
    /// What the line was transcribed as, if known. Only helps place short lines such as "OK"; the text decides the rest.
    public var language: SpokenLanguage?
    /// Who said it, when Baruch could tell: a name, or "Speaker 2". On the user's side only for someone else in the room.
    public var speaker: String?
    /// The text in the language the user reads in. Nil when it is in that language already, or isn't translated.
    public var translation: String?

    public init(id: UUID = UUID(), side: Side, time: Date, text: String, isFinal: Bool = true, language: SpokenLanguage? = nil,
                speaker: String? = nil) {
        (self.id, self.side, self.time, self.text, self.isFinal, self.language) = (id, side, time, text, isFinal, language)
        self.speaker = speaker
    }

    /// Whether a line heard in another language is reason enough for a Translation tab. A word or two may only have sounded like one.
    public static func isSurelyAnotherLanguage(_ text: String) -> Bool { text.split(whereSeparator: \.isWhitespace).count >= 3 }

    /// What the line is shown under.
    public var label: String {
        guard let speaker else { return side.label }
        return side == .me ? String(localized: "\(speaker) (in the room)") : speaker
    }

    /// What a line of the other side is shown under when it has no name.
    public static var unnamed: String { Side.them.label }

    /// The name the user can change. Nil for their own lines and for those shown without one.
    var changeableName: String? {
        guard let speaker else { return side == .them ? Self.unnamed : nil }
        return speaker.isEmpty || speaker == Side.me.label ? nil : speaker
    }

    /// Whether the name stands for no one in particular, so the user may want to give one.
    var isUnnamed: Bool {
        guard let name = changeableName?.components(separatedBy: " · ").first else { return false }
        if Self.isReserved(name) { return true }
        return Int(name.filter(\.isNumber)).map { ["Speaker \($0)", String(localized: "Speaker \($0)")].contains(name) } ?? false
    }

    /// Words that already mean something in a transcript, so nobody can be called that.
    public static func isReserved(_ name: String) -> Bool {
        ["Me", "Them", "Someone", Side.me.label, Side.them.label, String(localized: "Someone")].contains { isSame($0, name) }
    }

    /// Whether two names are one, as the user would type it.
    static func isSame(_ a: String, _ b: String) -> Bool {
        func words(_ name: String) -> String { name.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return words(a).compare(words(b), options: .caseInsensitive) == .orderedSame
    }
}

// MARK: Problems

public enum Problem: Hashable, Sendable {
    case microphonePermission
    case screenRecordingPermission
    case claudeNotInstalled
    case claudeNotLoggedIn
    /// Transcription carries on; notes and answers wait.
    case usageLimit(resets: Date?, PlanLimit = .unknown(nil))
    /// The AI kept failing, so what nobody asked for waits and is tried again now and then. Why, as a sentence.
    case paused(why: String, onlyLookups: Bool)
    /// The AI doesn't help during calls, so there is only a transcript until the call ends. Why, as a sentence.
    case transcriptOnly(String)
    /// The meeting app has been silent since the call began, which usually means it's muted there.
    case noSound(String)
    /// In a call that hears nothing else.
    case noMicrophone
    /// The last update of the notes failed, and why.
    case notesFailed(String)
    case failure(title: String, detail: String)
    case other(String)
}

/// Which limit of the AI's plan is reached.
public enum PlanLimit: Hashable, Sendable {
    case fiveHour, weekly, spending
    /// Of this model only.
    case model(String)
    /// What the AI's program said about it, if anything.
    case unknown(String?)
}

public enum ClaudeAccount: Equatable, Sendable {
    case checking
    /// `name` is whatever identifies the login, usually an email; `detail` the plan or organization.
    case signedIn(name: String, detail: String?)
    case notInstalled
    case notLoggedIn
    /// Private is picked, which asks no AI.
    case notNeeded
    /// Set up, but no help during a call. Why, as a sentence.
    case unavailable(String)
}

/// Why a call hears only the microphone.
public enum MicrophoneOnly: Sendable {
    /// The user picked it, for people in one room.
    case chosen
    /// macOS doesn't let the app record other apps' sound, so there was nothing else to pick.
    case noPermission
}

// MARK: Before a call

public struct MeetingApp: Identifiable, Equatable {
    public struct Window: Identifiable, Equatable, Sendable {
        public var id: String
        public var title: String
        public init(id: String, title: String) { (self.id, self.title) = (id, title) }
    }

    public var id: String
    public var name: String
    public var icon: NSImage?
    public var windows: [Window]

    public init(id: String, name: String, icon: NSImage? = nil, windows: [Window] = []) {
        (self.id, self.name, self.icon, self.windows) = (id, name, icon, windows)
    }
}

/// The app Baruch picks when the user doesn't.
public struct AutomaticApp: Equatable, Sendable {
    public enum Reason: Sendable { case microphone, sound, lastTime }
    public var id: MeetingApp.ID
    public var reason: Reason
    public init(id: String, reason: Reason) { (self.id, self.reason) = (id, reason) }
}

public enum AssistantProvider: String, CaseIterable, Identifiable, Sendable {
    case claude, codex, agy, copilot
    /// No AI at all: nothing said leaves this Mac, and a model on it writes the notes after the call.
    case `private`
    public var id: Self { self }
    public var label: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex CLI"
        case .agy: "Antigravity CLI"
        case .copilot: "GitHub Copilot CLI"
        case .private: String(localized: "Private, on this Mac")
        }
    }

    /// The stored choice, if it is still offered, or else Claude Code. `useCodex` is how it was stored before there were three.
    public static func picked(stored: String?, useCodex: Bool) -> AssistantProvider {
        stored.flatMap(AssistantProvider.init) ?? (useCodex ? .codex : .claude)
    }
}

/// The models of the AI that is picked, for Settings.
public struct ModelOptions: Equatable, Sendable {
    public struct Choice: Identifiable, Equatable, Sendable {
        public var id: String, name: String
        public init(id: String, name: String) { (self.id, self.name) = (id, name) }
    }
    /// Without any there is no setting.
    public var choices: [Choice]
    /// The one in use: what the user picked, or else the default.
    public var used: String
    /// The user picked this one, but it isn't there.
    public var gone: String?

    public init(choices: [Choice] = [], used: String = "", gone: String? = nil) { (self.choices, self.used, self.gone) = (choices, used, gone) }

    public var usedName: String { choices.first { $0.id == used }?.name ?? used }
}

/// What the user picks before a call.
public struct CallSetup: Equatable, Sendable {
    public var provider = AssistantProvider.claude
    /// Nil leaves it to Baruch.
    public var appID: MeetingApp.ID?
    /// Hears the microphone and no app, whatever `appID` is. Baruch never picks this by itself.
    public var microphoneOnly: Bool
    /// Nil follows the app's front window.
    public var windowID: MeetingApp.Window.ID?
    public var language: LanguageSetting
    /// Helps tell questions for the user from questions for someone else.
    public var userName: String
    public var background: String
    /// Whether Baruch may look things up during calls, and also on the web. Remembered; what the user changes during a call
    /// is for that call only.
    public var looksThingsUp = true, searchesWeb = true
    /// Whether answers, live notes and lookups come by themselves. Remembered in the same way.
    public var isProactive = true
    /// Whether the AI translates the call, where it can, rather than macOS. Remembered.
    public var translatesWithAssistant = true
    /// Whether the user lifted the lock that keeps Claude Code to reading, so that only its instructions do. Remembered.
    public var isClaudeUnlocked = false
    /// The model for notes and answers, of those of `provider`. Nil is the default. Remembered for each provider.
    public var model: String?

    public init(appID: String? = nil, microphoneOnly: Bool = false, windowID: String? = nil, language: LanguageSetting = .english, userName: String = "",
                background: String = "") {
        (self.appID, self.microphoneOnly, self.windowID, self.language) = (appID, microphoneOnly, windowID, language)
        (self.userName, self.background) = (userName, background)
    }
}

public struct PreCall: Equatable {
    public var apps: [MeetingApp]
    /// Used unless the user picks another app.
    public var automaticApp: AutomaticApp?
    public var account: ClaudeAccount
    public var problems: [Problem]
    public var hebrewModelReady: Bool
    /// An earlier call had Hebrew in it.
    public var heardHebrew: Bool
    public var isStarting: Bool
    /// The user pressed Start before there was a call, so Baruch starts when one begins.
    public var isWaiting: Bool
    public var files: [AttachedFile] = []
    /// What became of the paths in the background notes.
    public var typedFiles: [TypedFile] = []

    public init(apps: [MeetingApp] = [], automaticApp: AutomaticApp? = nil, account: ClaudeAccount = .checking,
                problems: [Problem] = [], hebrewModelReady: Bool = true, heardHebrew: Bool = false, isStarting: Bool = false, isWaiting: Bool = false) {
        self.apps = apps
        self.automaticApp = automaticApp
        self.account = account
        self.problems = problems
        self.hebrewModelReady = hebrewModelReady
        self.heardHebrew = heardHebrew
        self.isStarting = isStarting
        self.isWaiting = isWaiting
    }
}

// MARK: During a call

public enum CallStatus: Sendable { case preparing, listening, paused, finishing }

/// Elapsed time that the views tick themselves.
public struct CallClock: Equatable, Sendable {
    public var accumulated: TimeInterval
    /// Nil while paused.
    public var runningSince: Date?

    public init(accumulated: TimeInterval = 0, runningSince: Date? = nil) {
        (self.accumulated, self.runningSince) = (accumulated, runningSince)
    }

    public func elapsed(at now: Date = Date()) -> TimeInterval {
        accumulated + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }
}

public struct SuggestedAnswer: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case thinking, streaming, done
        /// Claude had nothing to base an answer on; `text` says what is missing.
        case notSure
        case failed(String)
    }

    public var id: UUID
    /// Nil when the user asked for an answer without a detected question.
    public var question: String?
    public var text: String
    public var state: State
    /// For a big question, points to raise in order. They replace `text`.
    public var hints: [Hint]
    /// The user has already replied, so the answer can step back.
    public var isSpent: Bool

    public struct Hint: Equatable, Sendable {
        public var text: String
        public var isCovered: Bool
        public init(_ text: String, isCovered: Bool = false) { (self.text, self.isCovered) = (text, isCovered) }
    }

    public init(id: UUID = UUID(), question: String?, text: String = "", state: State = .thinking, hints: [Hint] = [], isSpent: Bool = false) {
        (self.id, self.question, self.text, self.state, self.hints, self.isSpent) = (id, question, text, state, hints, isSpent)
    }
}

public struct LiveNotes: Equatable, Sendable {
    /// The panel shows the first three.
    public var followUps: [String]
    public var summary: String
    public var decisions: [String]

    public init(followUps: [String] = [], summary: String = "", decisions: [String] = []) {
        (self.followUps, self.summary, self.decisions) = (followUps, summary, decisions)
    }

    var isEmpty: Bool { followUps.isEmpty && summary.isEmpty && decisions.isEmpty }
}

/// Reading the call in another language than the one spoken.
public struct LiveTranslation: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case ready
        /// macOS can translate these, once the user has downloaded them. Language codes such as "en".
        case needsDownload(from: String, to: String)
    }

    /// What the call is translated to. Nil while nothing is.
    public var language: LanguageSetting?
    /// Whether there is anything to read in another language, so there is a tab for it.
    public var isShown: Bool
    /// What the user can choose to read in. Empty when that is settled by the language picked before the call.
    public var choices: [LanguageSetting]
    public var state: State
    /// Translations of the questions asked and of those the user could ask, by the original.
    public var questions: [String: String]

    public init(language: LanguageSetting? = nil, isShown: Bool = false, choices: [LanguageSetting] = [], state: State = .ready, questions: [String: String] = [:]) {
        (self.language, self.isShown, self.choices, self.state, self.questions) = (language, isShown, choices, state, questions)
    }
}

/// A window or display the user may be presenting.
public struct ShareSource: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case window, display }
    public var id: String
    public var name: String
    public var kind: Kind
    public init(id: String, name: String, kind: Kind) { (self.id, self.name, self.kind) = (id, name, kind) }
}

/// The transcript is behind the talk. Rounded, so the screen doesn't change every second.
public struct CatchingUp: Equatable, Sendable {
    public let title: String
    public let detail: String

    /// Nil when it isn't worth mentioning. Both times in seconds.
    public init?(sound: Double, timeLeft: Double, isOver: Bool) {
        if isOver {
            guard timeLeft > 5 else { return nil }
            title = String(localized: "Writing down the rest of the call")
            let name = Brand.name
            detail = if let minutes = Self.minutes(timeLeft) { String(localized: "About \(minutes) min left. Keep \(name) open.") }
                else { String(localized: "Less than a minute left. Keep \(name) open.") }
        } else {
            guard sound > 45 else { return nil }
            title = String(localized: "This Mac can't keep up")
            detail = if let minutes = Self.minutes(sound) { String(localized: "The text is about \(minutes) min behind. Nothing is lost.") }
                else { String(localized: "The text is less than a minute behind. Nothing is lost.") }
        }
    }

    public static func duration(_ seconds: Double) -> String {
        minutes(seconds).map { String(localized: "about \($0) min") } ?? String(localized: "less than a minute")
    }

    /// Nil under a minute.
    private static func minutes(_ seconds: Double) -> Int? { seconds < 60 ? nil : Int((seconds / 60).rounded()) }
}

/// Something found for the user during a call, or being looked for. Nobody on the call said it.
public struct LookedUp: Identifiable, Equatable, Sendable {
    public struct Fact: Equatable, Sendable {
        /// Where it was read, in words. Never a link: it may come from a stranger's message or page.
        public var text, source: String
        public init(text: String, source: String) { (self.text, self.source) = (text, source) }
    }
    public enum State: Equatable, Sendable { case looking, found, nothing, failed(String) }
    /// `call` is what Baruch found by itself about the call as a whole, in more than one place.
    public enum Place: Sendable { case accounts, web, files, call }

    public var id: UUID
    /// Empty until it is known what to look for.
    public var query: String
    public var place: Place
    public var state: State
    public var facts: [Fact]

    public init(id: UUID = UUID(), query: String = "", place: Place = .accounts, state: State = .found, facts: [Fact] = []) {
        (self.id, self.query, self.place, self.state, self.facts) = (id, query, place, state, facts)
    }
}

/// A file the user gave for a call.
public struct AttachedFile: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case reading
        /// `note` says what is missing from it, if anything.
        case ready(note: String?)
        case failed(String)
    }
    public let id: UUID
    public var name: String
    public var state: State

    public init(id: UUID = UUID(), name: String, state: State = .ready(note: nil)) { (self.id, self.name, self.state) = (id, name, state) }
}

/// A path the user wrote in the notes before a call, once it was looked at.
public struct TypedFile: Equatable, Sendable {
    public var name: String
    /// Nil if the file was added.
    public var problem: String?
    public init(name: String, problem: String? = nil) { (self.name, self.problem) = (name, problem) }
}

/// Where the assistant can look things up during a call.
public struct LookupPlaces: Equatable, Sendable {
    public var accounts, web: Bool
    public init(accounts: Bool = false, web: Bool = false) { (self.accounts, self.web) = (accounts, web) }
    public var isEmpty: Bool { !accounts && !web }
}

/// Words that are still being spoken, to look at until their line is in the transcript. It isn't one of its lines, so nothing that
/// uses those can take it for one.
public struct LiveDraftText: Identifiable, Equatable, Sendable {
    public var side: Side
    /// As for a line. Nobody's name is known yet.
    public var speaker: String?
    /// When the speech began: its line will go there.
    public var time: Date
    public var text: String
    public var id: Side { side }

    public init(side: Side, speaker: String? = nil, time: Date, text: String) { (self.side, self.speaker, self.time, self.text) = (side, speaker, time, text) }

    /// The line it will be, for its place and the name above it.
    var line: TranscriptLine { TranscriptLine(side: side, time: time, text: text, isFinal: false, language: .hebrew, speaker: speaker) }
}

/// Whether nothing of a call goes to an AI.
public enum LivePrivacy: Equatable, Sendable {
    case none, whole
    /// Only since the user made it so. Before, this AI may have got some of it.
    case since(String)
}

public struct LiveCall: Equatable, Sendable {
    public var title: String
    public var language: LanguageSetting
    /// What is being spoken now; nil while working it out. May change during the call. Ignored unless `language` is automatic.
    public var detectedLanguage: SpokenLanguage?
    public var status: CallStatus
    public var clock: CallClock
    /// Oldest first.
    public var answers: [SuggestedAnswer]
    /// The one to show. Nil shows the last.
    public var currentAnswerID: SuggestedAnswer.ID?
    public var answersAutomatically: Bool
    public var notes: LiveNotes
    public var notesUpdatedAt: Date?
    public var isUpdatingNotes: Bool
    /// False while Claude isn't ready, so nothing offers to ask it.
    public var hasClaude: Bool
    public var transcript: [TranscriptLine]
    /// At most one for each side. Only the transcript tab shows them.
    public var drafts: [LiveDraftText] = []
    public var shareSources: [ShareSource]
    public var sharingID: ShareSource.ID?
    public var problems: [Problem]
    /// Set when only the microphone is heard. The lines of anyone but the user are `them` then.
    public var microphoneOnly: MicrophoneOnly?
    /// Whether the user can be told from others by voice. Only matters with `microphoneOnly`.
    public var knowsUserVoice: Bool
    /// The call seems to be over, and listening stops then.
    public var endsAt: Date?
    public var catchingUp: CatchingUp?
    /// Oldest first.
    public var lookups: [LookedUp] = []
    /// Empty hides everything about lookups.
    public var lookupPlaces = LookupPlaces()
    public var looksThingsUp = true, searchesWeb = true
    /// What the user gave for this call. They are used also when lookups are off.
    public var files: [AttachedFile] = []
    public var translation = LiveTranslation()
    public var privacy = LivePrivacy.none
    public var isPrivate: Bool { privacy != .none }

    /// Whether a lookup has anywhere to go.
    var canLookUp: Bool { files.contains { if case .ready = $0.state { true } else { false } } || looksThingsUp && (lookupPlaces.accounts || lookupPlaces.web && searchesWeb) }

    public init(title: String, language: LanguageSetting = .automatic, detectedLanguage: SpokenLanguage? = nil, status: CallStatus = .listening, clock: CallClock = CallClock(),
                answers: [SuggestedAnswer] = [], currentAnswerID: SuggestedAnswer.ID? = nil, answersAutomatically: Bool = true, notes: LiveNotes = LiveNotes(), notesUpdatedAt: Date? = nil,
                isUpdatingNotes: Bool = false, hasClaude: Bool = true, transcript: [TranscriptLine] = [],
                shareSources: [ShareSource] = [], sharingID: String? = nil, problems: [Problem] = [], microphoneOnly: MicrophoneOnly? = nil, knowsUserVoice: Bool = true,
                endsAt: Date? = nil, catchingUp: CatchingUp? = nil) {
        (self.microphoneOnly, self.knowsUserVoice) = (microphoneOnly, knowsUserVoice)
        self.catchingUp = catchingUp
        self.endsAt = endsAt
        self.title = title
        self.language = language
        self.detectedLanguage = detectedLanguage
        self.status = status
        self.clock = clock
        self.answers = answers
        self.currentAnswerID = currentAnswerID
        self.answersAutomatically = answersAutomatically
        self.notes = notes
        self.notesUpdatedAt = notesUpdatedAt
        self.isUpdatingNotes = isUpdatingNotes
        self.hasClaude = hasClaude
        self.transcript = transcript
        self.shareSources = shareSources
        self.sharingID = sharingID
        self.problems = problems
    }
}

/// Loudness per side, 0...1. Kept out of `LiveCall` because it changes many times a second.
public struct AudioLevels: Equatable, Sendable {
    public var me: Float
    public var them: Float
    public init(me: Float = 0, them: Float = 0) { (self.me, self.them) = (me, them) }
}

// MARK: After a call

public struct ActionItem: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var task: String
    /// Only when someone said it on the call.
    public var owner: String?
    public var due: String?

    public init(id: UUID = UUID(), task: String, owner: String? = nil, due: String? = nil) {
        (self.id, self.task, self.owner, self.due) = (id, task, owner, due)
    }
}

public struct CallReport: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case writing, ready, failed(Problem)
        /// The call ended without final notes, for example because the app quit.
        case notWritten
        /// The notes of a private call, which come by themselves once this Mac can write them.
        case waiting(Wait)
    }
    /// What notes wait for, as a sentence, and whether that is a model on this Mac, which the user can do something about.
    public struct Wait: Equatable, Sendable {
        public var text: String, needsModel: Bool
        public init(text: String, needsModel: Bool = false) { (self.text, self.needsModel) = (text, needsModel) }
    }

    public var id: UUID
    public var title: String
    public var appName: String
    public var date: Date
    public var duration: TimeInterval
    public var state: State
    /// What went wrong while recording, such as the meeting app quitting.
    public var problem: Problem?
    /// Until `state` is ready, the last notes from during the call. The same goes for `decisions`.
    public var summary: String
    public var decisions: [String]
    public var actionItems: [ActionItem]
    public var transcript: [TranscriptLine]
    /// What was found during the call.
    public var lookups: [LookedUp] = []
    /// The names of the files the user gave.
    public var files: [String] = []
    /// The last save failed.
    public var isUnsaved = false
    /// Nothing of it went to an AI after it was made private.
    public var isPrivate = false
    /// Apple's built-in model wrote the notes, which makes more mistakes.
    public var isByApple = false

    var hasTranslation: Bool { transcript.contains { $0.translation != nil && TranscriptLine.isSurelyAnotherLanguage($0.text) } }

    public init(id: UUID = UUID(), title: String, appName: String, date: Date, duration: TimeInterval,
                state: State = .ready, problem: Problem? = nil, summary: String = "", decisions: [String] = [], actionItems: [ActionItem] = [], transcript: [TranscriptLine] = []) {
        self.id = id
        self.title = title
        self.appName = appName
        self.date = date
        self.duration = duration
        self.state = state
        self.problem = problem
        self.summary = summary
        self.decisions = decisions
        self.actionItems = actionItems
        self.transcript = transcript
    }
}

// MARK: History

public struct PastCall: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var appName: String
    public var date: Date
    public var duration: TimeInterval
    /// Where the search text was found, if it wasn't the title.
    public var snippet: String?
    /// What the list says about its notes, if they aren't finished.
    public var status: String?

    public init(id: UUID = UUID(), title: String, appName: String, date: Date, duration: TimeInterval, snippet: String? = nil, status: String? = nil) {
        (self.id, self.title, self.appName, self.date, self.duration) = (id, title, appName, date, duration)
        (self.snippet, self.status) = (snippet, status)
    }
}

/// The call being recorded, pinned at the top of the list.
public struct OngoingCall: Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var status: CallStatus
    public var clock: CallClock
    public init(id: UUID, title: String, status: CallStatus, clock: CallClock) {
        (self.id, self.title, self.status, self.clock) = (id, title, status, clock)
    }
}

// MARK: Setup

public struct HebrewSetup: Equatable, Sendable {
    public enum Download: Equatable, Sendable {
        case notStarted
        /// 0...1
        case running(Double)
        case failed(String)
        case done
    }

    public var hasWhisper: Bool
    public var download: Download
    /// It failed, and is tried again without the user.
    public var triesAgain: Bool

    public init(hasWhisper: Bool, download: Download = .notStarted, triesAgain: Bool = false) {
        (self.hasWhisper, self.download, self.triesAgain) = (hasWhisper, download, triesAgain)
    }
}

/// The model on this Mac that writes the notes of private calls.
public struct PrivateSetup: Equatable, Sendable {
    public enum Choice: Sendable { case gemma, apple }
    /// Nil until the user was asked.
    public var choice: Choice?
    /// Of Gemma, the one that is recommended.
    public var download: HebrewSetup.Download
    /// False if this Baruch comes without what runs it, or with `gemmaProblem`.
    public var canDownload: Bool
    /// Why this Mac can't run it, as a sentence. Nil if it can.
    public var gemmaProblem: String?
    /// Why Apple's model can't be used, as a sentence. Nil if it can.
    public var appleProblem: String?
    /// In bytes, also of a part of the download.
    public var sizeOnDisk: Int64

    public init(choice: Choice? = nil, download: HebrewSetup.Download = .notStarted, canDownload: Bool = true, gemmaProblem: String? = nil, appleProblem: String? = nil, sizeOnDisk: Int64 = 0) {
        (self.choice, self.download, self.canDownload, self.gemmaProblem, self.appleProblem, self.sizeOnDisk) = (choice, download, canDownload, gemmaProblem, appleProblem, sizeOnDisk)
    }

    static let modelSize = "4.6 GB"
    private var size: String { sizeOnDisk.formatted(.byteCount(style: .file)) }

    /// Gemma is here, but the user chose Apple's model.
    var canSwitchToGemma: Bool { canDownload && download == .done && choice == .apple }

    /// What writes the notes now, for Settings.
    var status: String {
        switch download {
        case .done where canDownload && choice != .apple: String(localized: "Gemma 4 writes them on this Mac. It takes \(size).")
        case .running: String(localized: "Downloading Gemma 4 (\(Self.modelSize)). Notes of private calls wait for it.")
        case .failed(let reason) where canDownload: reason
        case .notStarted, .done, .failed:
            if choice == .gemma, let gemmaProblem { String(localized: "Only a transcript for now. \(gemmaProblem)") }
            else if choice == .gemma { String(localized: "Gemma 4 isn't downloaded yet (\(Self.modelSize)). Notes of private calls wait for it.") }
            else if let appleProblem { String(localized: "Only a transcript for now. \(appleProblem)") }
            else if canSwitchToGemma { String(localized: "Apple's built-in model writes them on this Mac. Gemma 4 is more reliable, and is here already (\(size)).") }
            else if let gemmaProblem { String(localized: "Apple's built-in model writes them on this Mac. Gemma 4 is more reliable. \(gemmaProblem)") }
            else { String(localized: "Apple's built-in model writes them on this Mac. Gemma 4, a download of \(Self.modelSize), is more reliable.") }
        }
    }
}
