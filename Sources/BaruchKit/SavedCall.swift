import BaruchBlood
import BaruchNotes
import Foundation

/// One call as it is kept on this Mac: words only, never sound.
///
/// These types are separate from the ones in BaruchNotes on purpose, so changing those never makes old files unreadable.
/// Anything added here later has to be optional for the same reason.
public struct SavedCall: Codable, Equatable, Identifiable, Sendable {
    public struct Line: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        public var isMe: Bool
        public var time: Date
        public var text: String
        /// Who on the other side said it, when Baruch could tell. Missing in calls saved before it could.
        public var name: String?
        /// In the language the user read the call in. Missing for a line that was in it already, or wasn't translated.
        public var translation: String?
    }

    public struct Item: Codable, Equatable, Sendable {
        public var task: String
        public var owner: String?
        public var due: String?
    }

    /// The latest notes from during the call.
    public struct Notes: Codable, Equatable, Sendable {
        public var summary = ""
        public var decisions: [String] = []
        public var followUps: [String] = []
    }

    /// Written from the whole transcript after the call.
    public struct Final: Codable, Equatable, Sendable {
        public var summary: String
        public var decisions: [String]
        public var actionItems: [Item]
        /// Words that were misheard. The transcript keeps what was heard; these are applied when it's shown.
        public var corrections: [Fix]?
        /// Apple's built-in model wrote these, so they are shown with a warning. Missing for every other. It is about these notes, so
        /// new ones begin without it.
        public var isByApple: Bool?
    }

    /// Something Baruch found during the call. Nobody said it.
    public struct Lookup: Codable, Equatable, Sendable {
        public struct Fact: Codable, Equatable, Sendable { public var text, source: String }
        public var id: UUID
        public var time: Date
        public var query: String
        /// On the web, or else in the user's own accounts.
        public var isWeb: Bool
        public var facts: [Fact]
        /// In the files the user gave. Then `isWeb` is false.
        public var isFile: Bool?
        /// About the call as a whole, from several places, of which each fact's source tells. Then `isWeb` is false.
        public var isAboutCall: Bool?
    }

    public struct Fix: Codable, Equatable, Sendable { public var heard, meant: String }

    public var id: UUID
    public var title: String
    public var appName: String
    public var began: Date
    public var duration: TimeInterval
    public var isHebrew: Bool
    /// Missing in calls saved when there were only two, which `isHebrew` tells apart.
    public var language: NotesLanguage?
    public var userName = ""
    public var participants: [String] = []
    public var background = ""
    public var transcript: [Line] = []
    public var notes = Notes()
    /// Nil until the final notes are written, which can also happen long after the call.
    public var final: Final?
    /// Only the microphone was heard. Then `isMe` is true only for lines in the user's own voice, and every other line has a
    /// name. Missing in calls that recorded an app.
    public var microphoneOnly: Bool?
    /// What was looked up during the call and found. Missing when there was nothing, and in calls saved before there were lookups.
    public var lookups: [Lookup]?
    /// The names of the files the user gave for the call. Nothing else of them is kept.
    public var files: [String]?
    /// Nothing of it goes to an AI, now or later: a model on this Mac writes its notes. Missing when it isn't so. Once set it stays.
    public var isPrivate: Bool?
    /// In how many runs of Baruch the model on this device failed to write its notes. Gone when they are there.
    public var privateFailures: Int?
}

// MARK: From and to BaruchNotes

extension SavedCall.Notes {
    init(_ notes: LiveNotes) { self.init(summary: notes.summary, decisions: notes.decisions, followUps: notes.followUps) }
}

extension SavedCall.Final {
    init(_ summary: CallSummary) {
        self.init(summary: summary.summary, decisions: summary.decisions,
                  actionItems: summary.actionItems.map { .init(task: $0.task, owner: $0.owner, due: $0.due) },
                  corrections: summary.corrections?.map { .init(heard: $0.heard, meant: $0.meant) })
    }
}

extension SavedCall.Lookup {
    /// Nil unless it found something.
    init?(_ lookup: BaruchNotes.Lookup) {
        guard lookup.state == .found else { return nil }
        self.init(id: lookup.id, time: lookup.askedAt, query: lookup.query, isWeb: lookup.kind == .web,
                  facts: lookup.facts.map { .init(text: $0.text, source: $0.source) }, isFile: lookup.kind == .files ? true : nil,
                  isAboutCall: lookup.isAboutCall ? true : nil)
    }
}

extension EarlierCall {
    /// The only way a saved call gets to an AI. Nil for a private one, and without notes, which also leaves out a call that was over before anything was said.
    package init?(_ call: SavedCall) {
        let summary = call.final?.summary ?? call.notes.summary
        guard call.isPrivate != true, !summary.isEmpty else { return nil }
        var people = call.participants
        for name in call.transcript.compactMap(\.name) where !people.contains(name) { people.append(name) }
        self.init(title: call.title, began: call.began, people: people, summary: summary, decisions: call.final?.decisions ?? call.notes.decisions,
                  openItems: call.final?.actionItems.map { [$0.owner.map { "\($0):" }, $0.task, $0.due.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ") } ?? call.notes.followUps,
                  transcript: { call.readable.map { "\($0.isMe ? "Me" : $0.name ?? "Them"): \($0.text)" }.joined(separator: "\n") })
    }
}

extension Renaming {
    /// What to change in text about a call where `names` are shown. Nothing for "Them" and "Someone", which are also just words.
    static func inText(_ was: String, to name: String, of names: [String]) -> [Renaming] {
        guard was != GivenNames.them, was != TranscriptLine.someone else { return [] }
        let others = Set(names).subtracting([was])
        let parts = CoreFunction.namesInText.ask {
            $0.put(was)
            $0.put(Array(others))
        } read: { try $0.texts() } orSwift: { SavedCall.namesInTextInSwift(was, others: others) }
        return parts.map { Renaming(was: $0, name: name, others: others) }
    }
}

extension SavedCall {
    /// What a call is called until its notes name it.
    var firstTitle: String { Self.title(app: appName, participants: participants, microphoneOnly: microphoneOnly == true) }

    static func title(app: String, participants: [String], microphoneOnly: Bool = false) -> String {
        if microphoneOnly {
            return participants.isEmpty ? String(localized: "Conversation") : String(localized: "Conversation with \(participants.formatted())")
        }
        return participants.isEmpty ? String(localized: "\(app) call") : String(localized: "Call with \(participants.formatted())")
    }

    /// The transcript as it is shown: misheard words put right, and one side's lines joined until it pauses
    /// or changes language: a line with a translation is never joined to one without.
    public var readable: [Line] {
        CoreFunction.readable.ask(room: transcript.reduce(1024) { $0 + $1.text.utf8.count + 32 }) { $0.putTranscript(of: self) } read: {
            try $0.list {
                let first = try $0.count()
                guard transcript.indices.contains(first) else { throw CoreError.unreadable }
                var line = transcript[first]
                line.text = try $0.text()
                line.translation = try $0.optional { try $0.text() }
                return line
            }
        } orSwift: { readableInSwift }
    }

    /// Everyone shown as `was`, in the transcript and the notes. False when nobody is.
    mutating func rename(_ was: String, to name: String) -> Bool {
        func isMeant(_ line: Line) -> Bool { line.name == was || line.name == nil && !line.isMe && was == GivenNames.them }
        guard transcript.contains(where: isMeant) else { return false }
        let hadFirstTitle = title == firstTitle
        for renaming in Renaming.inText(was, to: name, of: transcript.compactMap(\.name)) { apply(renaming, toTitle: !hadFirstTitle) }
        for i in transcript.indices where isMeant(transcript[i]) { transcript[i].name = name }
        return true
    }

    mutating func apply(_ renaming: Renaming, toTitle: Bool) {
        if toTitle { title = renaming.applied(to: title) }
        notes = .init(summary: renaming.applied(to: notes.summary), decisions: notes.decisions.map(renaming.applied), followUps: notes.followUps.map(renaming.applied))
        guard let old = final else { return }
        final?.summary = renaming.applied(to: old.summary)
        final?.decisions = old.decisions.map(renaming.applied)
        final?.actionItems = old.actionItems.map { .init(task: renaming.applied(to: $0.task), owner: $0.owner.map(renaming.applied), due: $0.due) }
    }

    var notesConfiguration: CallNotes.Configuration {
        .init(language: language ?? (isHebrew ? .hebrew : .english), background: background, userName: userName, participants: participants,
              microphoneOnly: microphoneOnly == true)
    }

    var linesForNotes: [TranscriptLine] {
        transcript.map { TranscriptLine(id: $0.id, speaker: $0.isMe ? .me : .them, time: $0.time, text: $0.text, name: $0.name) }
    }

    // MARK: Search

    /// Nil if the call doesn't contain `query`. Otherwise the text it was found in, or "" when that is the title.
    func match(_ query: String) -> String? {
        // In the order in which they are searched. The transcript is long, so it goes along only if the rest before it doesn't have it.
        let tasks = final?.actionItems.map { [$0.task, $0.owner, $0.due].compactMap { $0 }.joined(separator: " · ") } ?? []
        let before = [appName, participants.joined(separator: ", "), final?.summary ?? notes.summary] + (final?.decisions ?? notes.decisions) + tasks
        let after = (lookups ?? []).flatMap { [$0.query] + $0.facts.map(\.text) } + (files ?? []) + [background]
        return find(query, title: title, before: before) ?? find(query, title: "", isInTranscript: true, after: after)
    }

    private func find(_ query: String, title: String, before: [String] = [], isInTranscript: Bool = false, after: [String] = []) -> String? {
        CoreFunction.findInCall.ask(room: 4096) {
            $0.put(query)
            $0.put(title)
            $0.put(before)
            if isInTranscript { $0.putTranscript(of: self) } else { $0.putNoTranscript() }
            $0.put(after)
        } read: { try $0.optional { try $0.text() } } orSwift: { matchInSwift(query) }
    }

    // MARK: Apple's model

    /// Its notes of a private call are never shown or shared without a warning.
    package var isByApple: Bool { isPrivate == true && final?.isByApple == true }

    /// The summary for a file, a message or an email, below the warning if it needs one.
    var summaryToShare: String {
        let summary = final?.summary ?? notes.summary
        return isByApple ? CallWords.byApple(notesLanguage) + "\n\n" + summary : summary
    }

    // MARK: Markdown

    /// Everything about the call as one document, in the language of its notes.
    public var markdown: String {
        let locale = notesLanguage.locale
        let minutes = Duration.seconds(max(60, duration)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(locale))
        let lines = readable
        return CoreFunction.markdown.ask(room: lines.reduce(8192) { $0 + $1.text.utf8.count + 64 }) {
            $0.putNotes(of: self)
            $0.put(began.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(locale)))
            $0.put(minutes)
            $0.put(lines) {
                $0.put($1.isMe)
                $0.put($1.name)
                $0.put($1.time.formatted(.dateTime.hour().minute().second().locale(locale)))
                $0.put($1.text)
            }
        } read: { try $0.text() } orSwift: { markdownInSwift }
    }

    /// What the notes are in, which older files don't say.
    var notesLanguage: NotesLanguage { language ?? (isHebrew ? .hebrew : .english) }

    /// Nothing said on a call may become a link, an image or HTML in the file.
    static func withoutLinks(_ markdown: String) -> String {
        CoreFunction.withoutLinks.ask(room: 2 * markdown.utf8.count + 64) { $0.put(markdown) } read: { try $0.text() } orSwift: { withoutLinksInSwift(markdown) }
    }

    // MARK: Sharing

    private func share(_ function: CoreFunction, orSwift swift: () -> String) -> String {
        function.ask(room: 8192) {
            $0.putNotes(of: self)
            $0.put(began.formatted(.dateTime.day().month(.wide).year().locale(notesLanguage.locale)))
        } read: { try $0.text() } orSwift: { swift() }
    }

    /// The notes without the transcript: what someone else would want to get.
    var plainText: String { share(.plainText) { plainTextInSwift } }

    /// The same with headings and lists, for pasting into an email or document.
    var html: String { share(.html) { htmlInSwift } }

    /// Opens a new message in whatever app the Mac uses for email. Nil if it can't be written as a link.
    var email: URL? { Self.email(title, signedText) }

    private static let signature = "Scribed by Baruch", home = "https://github.com/nelashvili/baruch"

    /// What is copied, emailed or shared: the notes, and at their end where they come from. A private call doesn't tell that Baruch was there.
    var signedText: String { isPrivate == true ? plainText : plainText + "\n\(Self.signature): \(Self.home)\n" }

    /// The line goes inside of what the notes are in, so it is on the same side as they are, also in Hebrew.
    var signedHTML: String {
        let html = html, end = "</div>"
        guard isPrivate != true, html.hasSuffix(end) else { return html }
        return html.dropLast(end.count) + "<p><a href=\"\(Self.home)\">\(Self.signature)</a></p>" + end
    }

    static func email(_ title: String, _ text: String) -> URL? {
        // Everything but letters and digits is escaped, so nothing said on a call can add a recipient.
        let link: String? = CoreFunction.email.ask(room: 3 * (title.utf8.count + text.utf8.count) + 1024) {
            $0.put(title)
            $0.put(text)
        } read: { try $0.text() } orSwift: { emailInSwift(title, text) }
        return link.flatMap(URL.init(string:))
    }

    /// A name for the exported file.
    var fileName: String { Self.fileName(title, began) }

    static func fileName(_ title: String, _ date: Date) -> String {
        let day = date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        return CoreFunction.callFileName.ask {
            $0.put(title)
            $0.put(day)
        } read: { try $0.text() } orSwift: { fileNameInSwift(title, day) }
    }
}

// What saved_calls.blood reads of a call.
extension Packer {
    fileprivate mutating func putTranscript(of call: SavedCall) {
        put(call.transcript) {
            $0.put($1.isMe)
            $0.put($1.name)
            $0.put($1.time.timeIntervalSinceReferenceDate)
            $0.put($1.text)
            $0.put($1.translation)
        }
        put(call.final?.corrections ?? []) {
            $0.put($1.heard)
            $0.put($1.meant)
        }
    }

    fileprivate mutating func putNoTranscript() {
        put(count: 0)
        put(count: 0)
    }

    fileprivate mutating func putNotes(of call: SavedCall) {
        put(call.notesLanguage)
        put(call.isHebrew)
        put(call.title)
        put(call.appName)
        put(call.userName)
        put(call.participants)
        put(call.summaryToShare)
        put(call.final?.decisions ?? call.notes.decisions)
        put(call.final?.actionItems) {
            $0.put($1) {
                $0.put($1.task)
                $0.put($1.owner)
                $0.put($1.due)
            }
        }
        put(call.files ?? [])
        put(call.lookups ?? []) {
            $0.put($1.query)
            $0.put($1.facts) {
                $0.put($1.text)
                $0.put($1.source)
            }
        }
    }
}
