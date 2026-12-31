import BaruchCore
import BaruchNotes
import BaruchVoices
import Foundation
import Observation

/// One call at a time on the phone, from the first line to the final notes: the Mac's `CallSession` without the recording and
/// the speech engines, which are Kotlin's here. Lines come in finished, each with a description of the voice that said it.
@MainActor @Observable
final class PhoneCall {
    struct Settings: Codable, Equatable {
        var userName = ""
        /// Suggests answers, keeps a summary, looks things up and prepares a briefing by itself.
        var isProactive = true
        var looksThingsUp = true
        var searchesWeb = true
        var writesBriefing = true
        var tellsVoicesApart = true
        /// Nobody else translates on the phone.
        var translatesWithAssistant = true
        var hasKey = false
        /// Another number for each new key. The key itself never comes here.
        var keyNumber: Int?
        /// In dollars. Kotlin holds to it; here it only matters that it changed.
        var monthlyLimit: Double?
        /// Read-only tools of the accounts the user connected.
        var accountTools: [String] = []
    }

    struct Start: Decodable {
        var id: UUID
        var appName: String
        var participants: [String]
        /// Who was invited and may not be there.
        var guests: [String]?
        var background: String
        /// What the user picked: the language of the notes. Nil is automatic. Both are recognized whichever it is.
        var language: NotesLanguage?
        var microphoneOnly: Bool
    }

    struct Heard: Decodable {
        var isMe: Bool
        var text: String
        /// Seconds since 1970.
        var began, ended: Double
        var language: NotesLanguage
        /// Missing for clips too short to tell, and where the microphone may have heard the other side.
        var voice: [Float]?
    }

    struct Line: Identifiable {
        let id = UUID()
        let side: SpeakerLabels.Side
        let time: Date
        let text: String
        let language: NotesLanguage
        var voice: Int?
    }

    enum State: String, Encodable { case idle, listening, stopping }

    var settings = Settings() { didSet { if settings != oldValue { settingsChanged(from: oldValue) } } }
    private(set) var state = State.idle
    private(set) var lines: [Line] = []
    private(set) var speakerNames: [Line.ID: String] = [:]
    private(set) var callID: SavedCall.ID?
    private(set) var began: Date?
    private(set) var appName = ""
    private(set) var microphoneOnly = false
    /// What is spoken. Changes whenever someone speaks the other language.
    private(set) var language = NotesLanguage.english {
        didSet {
            notes?.language = notesLanguage
            notes?.spokenLanguage = language
        }
    }
    /// Suggested answers and questions are in the one spoken, since the user says them aloud.
    var notesLanguage: NotesLanguage { pickedLanguage ?? mainLanguage }
    /// What most of the call is in, by the number of words, so notes don't change language with every speaker.
    private var mainLanguage: NotesLanguage {
        var words: [NotesLanguage: Int] = [:]
        for line in lines { words[line.language, default: 0] += line.text.split(whereSeparator: \.isWhitespace).count }
        guard let most = words.values.max() else { return language }
        return words[language] == most ? language : words.first { $0.value == most }?.key ?? language
    }
    private(set) var notes: CallNotes?
    private(set) var setupError: ClaudeError?
    private(set) var briefing: String?
    private(set) var isBriefing = false
    private(set) var files: [CallFile] = []
    /// Called when a call is over: whether anything of it is saved, and whether its final notes are written.
    @ObservationIgnored var onDone: (UUID, _ isSaved: Bool, _ isWritten: Bool) -> Void = { _, _, _ in }

    /// What is said, in the language the user reads in. Each call has its own, so the last lines of one can still be translated when the next begins.
    private(set) var translator = LineTranslator(NoTranslator())
    @ObservationIgnored private var callTranslator = CallTranslator(macOS: NoTranslator())
    /// The user chose what to read this call in, rather than before it.
    private var isTranslationChosen = false
    @ObservationIgnored private var knownQuestions: [String] = []

    let library: CallLibrary
    private let myVoiceFile: URL
    private let makeAssistant: @MainActor (Settings) -> any Assistant
    @ObservationIgnored private var assistant: (any Assistant)?
    @ObservationIgnored private var pickedLanguage: NotesLanguage?
    @ObservationIgnored private var participants: [String] = []
    @ObservationIgnored private var guests: [String] = []
    @ObservationIgnored private var background = ""
    @ObservationIgnored private var groups: [SpeakerLabels.Side: CallVoices] = [:]
    @ObservationIgnored private var questions: QuestionFinder?
    @ObservationIgnored private var voiceNumbers: [SpeakerLabels.Key: Int] = [:]
    @ObservationIgnored private var myVoice: MyVoice?
    @ObservationIgnored private var spoken = SpokenNames()
    @ObservationIgnored private var spokenNames: [SpeakerLabels.Key: String] = [:]
    @ObservationIgnored private var foundNames: [Line.ID: String] = [:]
    @ObservationIgnored private var given = GivenNames()
    @ObservationIgnored private var sharedNames: [Line.ID: String] = [:]
    @ObservationIgnored private var heldBack: Set<Line.ID> = []
    @ObservationIgnored private(set) var tally = CallTally()
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var firstNotes: Task<Void, Never>?
    @ObservationIgnored private var briefingRun: Task<Void, Never>?

    init(folder: URL, makeAssistant: @escaping @MainActor (Settings) -> any Assistant, assistantForLibrary: @escaping @Sendable () async -> any Assistant) {
        // There is no Trash on the phone: the user is asked, and then it is gone.
        library = CallLibrary(store: FolderStore(folder: folder.appending(path: "calls"), trash: { try FileManager.default.removeItem(at: $0) }),
                              findAssistant: assistantForLibrary)
        myVoiceFile = folder.appending(path: "my-voice.json")
        self.makeAssistant = makeAssistant
    }

    // MARK: The call

    func start(_ start: Start) {
        guard state == .idle else { return }
        tally = CallTally()
        Usage.forgetProblems()
        (lines, speakerNames, foundNames, sharedNames, spokenNames, voiceNumbers) = ([], [:], [:], [:], [:], [:])
        (groups, questions) = ([.me: CallVoices(), .them: CallVoices()], QuestionFinder())
        spoken.cancel()
        (spoken, given, heldBack, setupError, briefing) = (SpokenNames(), GivenNames(), [], nil, nil)
        (appName, participants, background, microphoneOnly) = (start.appName, start.participants, start.background, start.microphoneOnly)
        guests = start.guests ?? []
        myVoice = settings.tellsVoicesApart ? MyVoice.load(from: myVoiceFile) : nil
        (callID, began, state, notes, assistant) = (start.id, Date(), .listening, nil, nil)
        pickedLanguage = start.language
        language = start.language ?? .english
        callTranslator = CallTranslator(macOS: NoTranslator(), pause: .seconds(20))
        callTranslator.allow(settings.translatesWithAssistant)
        translator = LineTranslator(callTranslator)
        translator.start(into: pickedLanguage.flatMap { CallLanguage(rawValue: $0.rawValue) })
        isTranslationChosen = false
        startNotes()
        keepUp()
    }

    /// Can be called again when the user has given a key meanwhile.
    private func startNotes() {
        guard settings.hasKey else { return setupError = .notLoggedIn }
        setupError = nil
        let assistant = CountingAssistant(makeAssistant(settings), in: tally.requests)
        var configuration = CallNotes.Configuration(
            language: notesLanguage, background: background, userName: settings.userName, participants: participants, interval: .seconds(60),
            answersAutomatically: settings.isProactive, answersWithin: 60, microphoneOnly: microphoneOnly)
        configuration.spokenLanguage = language
        configuration.lookups = lookupKinds
        configuration.files = files
        configuration.questions = questions
        configuration.earlierCalls = { [library, callID] in
            Array(library.calls.lazy.filter { $0.id != callID }.compactMap(EarlierCall.init).prefix(EarlierCall.most))
        }
        let notes = CallNotes(assistant: assistant, configuration: configuration)
        notes.isQuiet = !settings.isProactive
        (self.assistant, self.notes) = (notes.assistant, notes)  // What pauses the answers pauses the names and translations too.
        callTranslator.use(notes.assistant)
        translator.recheck()
        knownQuestions = []
        watchQuestions(of: notes)
        for line in lines where !heldBack.contains(line.id) { note(line) }
        notes.start()
        if settings.writesBriefing, settings.looksThingsUp, settings.isProactive, assistant.canLookUp { brief(notes, using: notes.assistant) }
        // The first summary shouldn't take the whole interval.
        firstNotes = Task {
            try? await Task.sleep(for: .seconds(45))
            if !Task.isCancelled { await notes.updateNotes(byItself: true) }
        }
    }

    private func brief(_ notes: CallNotes, using assistant: any Assistant) {
        let briefing = Briefing(language: notesLanguage, background: background, userName: settings.userName, participants: participants, meetingApp: appName)
        isBriefing = true
        briefingRun = Task { [weak self] in
            // One that fails or finds nothing just isn't there.
            var text: String?
            do { text = try await briefing.write(using: assistant).text } catch { if !Task.isCancelled { Usage.problem(.briefing, error) } }
            guard let self, self.notes === notes else { return }
            isBriefing = false
            guard let text, !Task.isCancelled else { return }
            self.briefing = text
            notes.addBriefing(text)
        }
    }

    private var lookupKinds: Set<LookupKind> { !settings.looksThingsUp ? [] : settings.searchesWeb ? [.accounts, .web] : [.accounts] }

    private func settingsChanged(from old: Settings) {
        if !(settings.writesBriefing && settings.looksThingsUp && settings.isProactive) {
            briefingRun?.cancel()
            isBriefing = false
        }
        callTranslator.allow(settings.translatesWithAssistant)
        let isOtherKey = settings.hasKey != old.hasKey || settings.keyNumber != old.keyNumber
        if isOtherKey || settings.monthlyLimit != old.monthlyLimit { notes?.assistant.startOver() }
        if isOtherKey { callTranslator.use(settings.hasKey ? assistant : nil) }  // A new key is tried at once.
        translator.recheck()
        notes?.answersAutomatically = settings.isProactive
        // The end of a call must not wake what it just ended.
        if state == .listening || !settings.isProactive { notes?.isQuiet = !settings.isProactive }
        notes?.lookups.allowed = lookupKinds
        if state == .listening, notes == nil, settings.hasKey { startNotes() }
    }

    /// Another call can start as soon as this returns. The final notes of this one follow.
    func stop(_ ending: CallTally.Ending = .user) {
        guard state == .listening, let id = callID else { return }
        state = .stopping
        notes?.lookups.stop()
        saving?.cancel()
        firstNotes?.cancel()
        briefingRun?.cancel()
        isBriefing = false
        heldBack.forEach(release)  // The final notes need the last words.
        nameVoices()
        updateNames()
        learnMyVoice()
        save()
        notes?.end()
        countUp()
        var values = tally.values(ending: ending, began: began, isKept: library.call(id) != nil)
        values[.fellBehind] = nil  // Nothing measures that on the phone.
        Usage.tell(.callEnded, values)
        notes?.letGoOfFiles()
        files = []
        state = .idle
        let translated = Task { [translator, callTranslator] in
            await translator.finish(within: .seconds(5))
            callTranslator.use(nil)
            keep(translator.lines, in: id)
            translator.stop()
        }
        guard library.call(id) != nil else { return onDone(id, false, false) }  // Nobody spoke, so nothing is kept.
        guard settings.hasKey else { return onDone(id, true, false) }
        // As it is now: another call may start before this is used.
        let names = lastNames(of: id)
        Task { [notes] in
            // The final notes should know who said what, or someone else's promise becomes the user's.
            let summary = await library.writeNotes(for: id, using: notes, after: names)
            await translated.value
            onDone(id, true, summary != nil)
        }
    }

    /// Tries again. The last call may still lack names, if there was no connection when it ended.
    func writeNotes(for id: UUID) async {
        var names: @MainActor @Sendable () async -> Void = {}
        if id == callID, state == .idle { names = lastNames(of: id) }
        if await library.writeNotes(for: id, after: names) != nil { onDone(id, true, true) }
    }

    /// Every two seconds, so a crash loses almost nothing.
    private func keepUp() {
        saving = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let self else { return }
                nameVoices()
                listenForNames()
                updateNames()
                shareNames()
                // Nobody may say anything more that would have it tried again.
                if isTranslationPaused { translator.recheck() }
                save()
                countUp()
            }
        }
    }

    private func countUp() { tally.look(at: notes, translated: translator.lines.count, translationProblems: callTranslator.takeFailures()) }

    private func save() {
        guard state != .idle, let callID, let began, !lines.isEmpty else { return }
        let old = library.call(callID), notesLanguage = notesLanguage
        var call = old ?? SavedCall(
            id: callID, title: SavedCall.title(app: appName, participants: participants, microphoneOnly: microphoneOnly), appName: appName, began: began,
            duration: 0, isHebrew: notesLanguage == .hebrew, userName: settings.userName, participants: participants, background: background,
            microphoneOnly: microphoneOnly ? true : nil)
        (call.isHebrew, call.language) = (notesLanguage == .hebrew, notesLanguage)
        call.transcript = lines.map { .init(id: $0.id, isMe: isMe($0), time: $0.time, text: $0.text, name: speakerNames[$0.id], translation: translator.lines[$0.id]?.text) }
        if let notes {
            call.notes = .init(notes.notes)
            let found = notes.lookups.shown.compactMap(SavedCall.Lookup.init)
            call.lookups = found.isEmpty ? nil : found
        }
        call.files = files.isEmpty ? nil : files.map(\.name)
        guard call != old || state == .stopping || library.isUnsaved(callID) else { return }
        call.duration = Date().timeIntervalSince(began)
        library.save(call)
    }

    // MARK: Lines

    func add(_ heard: Heard) {
        guard state == .listening else { return }
        let side: SpeakerLabels.Side = heard.isMe ? .me : .them, text = heard.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return }
        var line = Line(side: side, time: Date(timeIntervalSince1970: heard.began), text: text, language: heard.language)
        if settings.tellsVoicesApart, let voice = heard.voice {
            line.voice = groups[side]?.add(voice, seconds: heard.ended - heard.began)
        }
        if heard.language != language { language = heard.language }
        // The microphone can hear the other side from the speaker, a moment before or after their own line comes, so the
        // user's lines wait a little: an echo must not look like the user answering.
        if side == .me, !microphoneOnly, isEcho(line) { return }
        lines.insert(line, at: lines.lastIndex { $0.time <= line.time }.map { $0 + 1 } ?? 0)
        notes?.language = notesLanguage
        if microphoneOnly { speakerNames[line.id] = TranscriptLine.someone }  // Until its voice is known.
        nameVoices()
        updateNames()
        if side == .them {
            let echoes = Set(lines.filter { $0.side == .me && line.time.timeIntervalSince($0.time) < 30 && Self.repeats($0.text, text) }.map(\.id))
            lines.removeAll { echoes.contains($0.id) }
            translator.drop(echoes)
            return handOn(line)
        }
        guard !microphoneOnly else { return handOn(line) }
        heldBack.insert(line.id)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.release(line.id)
        }
    }

    private func release(_ id: Line.ID) {
        guard heldBack.remove(id) != nil, let line = lines.first(where: { $0.id == id }) else { return }
        if isEcho(line) { lines.removeAll { $0.id == id } } else { handOn(line) }
    }

    /// Once it is sure to stay.
    private func handOn(_ line: Line) {
        note(line)
        if let language = CallLanguage(rawValue: line.language.rawValue) { translator.add(line.id, line.text, in: language) }
    }

    private func note(_ line: Line) {
        let isMe = isMe(line)
        // Nobody needs an answer to their own question, so with only the microphone it takes a voice that isn't the user's.
        let mayBeUser = microphoneOnly && !isMe && !given.has(line.id)
            && !(line.voice.map { labels.roomVoices.contains($0) || given.voices[.init(side: .me, voice: $0)] != nil } ?? false)
        notes?.add(.init(id: line.id, speaker: isMe ? .me : .them, time: line.time, text: line.text, name: speakerNames[line.id]), mayBeUser: mayBeUser)
    }

    private func isEcho(_ line: Line) -> Bool {
        lines.contains { $0.side == .them && abs($0.time.timeIntervalSince(line.time)) < 15 && Self.repeats(line.text, $0.text) }
    }

    /// Whether most of a line's words are in the other. Short lines such as "yes" are never treated as echoes.
    static func repeats(_ line: String, _ other: String) -> Bool {
        func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let mine = words(line), theirs = Set(words(other))
        guard mine.count >= 4 else { return false }
        return Double(mine.filter(theirs.contains).count) / Double(mine.count) >= 0.8
    }

    /// With only the microphone that is told by voice: lines without a name are the user's.
    func isMe(_ line: Line) -> Bool { microphoneOnly ? speakerNames[line.id] == nil : line.side == .me }

    // MARK: Translation

    private var canTranslate: Bool { settings.hasKey && settings.translatesWithAssistant }
    /// Whether the user can choose what to read in. With a language picked before the call that is settled.
    var offersTranslation: Bool { canTranslate && pickedLanguage == nil && state == .listening }

    /// Whether there is anything to read in another language. What was translated stays, also when nobody can go on with it.
    var showsTranslation: Bool {
        guard translator.into != nil else { return false }
        if isTranslationChosen, canTranslate { return true }
        return lines.contains { line in
            guard let language = CallLanguage(rawValue: line.language.rawValue) else { return false }
            return (translator.translates(language) || translator.lines[line.id] != nil) && (isTranslationChosen || isSurelyAnotherLanguage(line.text))
        }
    }

    /// Claude failed, and is asked again a little later.
    var isTranslationPaused: Bool { translator.into != nil && canTranslate && translator.isUnsupported }

    /// Translates this call, with what was said so far, or stops with nil.
    func translate(to language: CallLanguage?) {
        guard state == .listening, language != translator.into else { return }
        translator.start(into: language)
        isTranslationChosen = language != nil
        for line in lines where !heldBack.contains(line.id) {
            if let spoken = CallLanguage(rawValue: line.language.rawValue) { translator.add(line.id, line.text, in: spoken, isEarlier: true) }
        }
        if let notes { translator.setQuestions(notes.questionsOnScreen) }
    }

    private func watchQuestions(of call: CallNotes) {
        let questions = withObservationTracking { call.questionsOnScreen } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.notes === call, self.state == .listening else { return }
                self.watchQuestions(of: call)
            }
        }
        // Answers change with every word written; most of the time their questions don't.
        if questions != knownQuestions { translator.setQuestions(questions) }
        knownQuestions = questions
    }

    /// The last translations come after the call was saved.
    private func keep(_ translations: [UUID: LineTranslator.Result], in id: UUID) {
        guard var call = library.call(id) else { return }
        for i in call.transcript.indices { call.transcript[i].translation = translations[call.transcript[i].id]?.text ?? call.transcript[i].translation }
        if call != library.call(id) { library.save(call) }
    }

    // MARK: Who is speaking

    private func voices(_ side: SpeakerLabels.Side) -> [SpeakerLabels.VoiceFacts] { groups[side]?.voices.map(SpeakerLabels.VoiceFacts.init) ?? [] }

    private var labels: SpeakerLabels {
        SpeakerLabels(lines: lines.map { .init(id: $0.id, side: $0.side, voice: $0.voice) }, them: voices(.them), mine: voices(.me), myVoice: myVoice?.voice,
                      spoken: spokenNames, numbers: voiceNumbers, microphoneOnly: microphoneOnly)
    }

    /// Follows voices that turned out to be one person.
    private func nameVoices() {
        for i in lines.indices {
            if let voice = lines[i].voice, let now = groups[lines[i].side]?.current(voice), now != voice { lines[i].voice = now }
        }
        spoken.follow { [groups] key in .init(side: key.side, voice: groups[key.side]?.current(key.voice) ?? key.voice) }
        spokenNames = spoken.names
    }

    private func updateNames() {
        let labels = labels
        voiceNumbers = labels.allNumbers
        foundNames = labels.names
        let new = given.apply(to: foundNames, lines: labels.lines, microphoneOnly: microphoneOnly)
        if new != speakerNames { speakerNames = new }
    }

    private func shareNames() {
        guard speakerNames != sharedNames else { return }
        notes?.name(speakerNames)
        sharedNames = speakerNames
    }

    private func labeledLines(room: Set<Int>) -> [SpokenNames.Labeled] {
        lines.map { line in
            let side: SpeakerLabels.Side = isMe(line) ? .me : .them
            return .init(key: line.voice.map { .init(side: line.side, voice: $0) }, isInRoom: side == .me && line.voice.map(room.contains) == true,
                         time: line.time, text: line.text, side: side)
        }
    }

    private func listenForNames() {
        guard settings.tellsVoicesApart, let assistant, state == .listening else { return }
        let labels = labels
        spoken.update(labeledLines(room: labels.roomVoices), unnamed: labels.unnamed.subtracting(given.voices.keys), participants: participants, guests: guests,
                      userName: settings.userName, language: notesLanguage, using: assistant)
        spokenNames = spoken.names
    }

    /// A last look for names once the call is over. Gives up soon, so the final notes aren't held up.
    private func lastNames(of id: UUID) -> @MainActor @Sendable () async -> Void {
        guard settings.tellsVoicesApart, let assistant else {
            spoken.cancel()
            return {}
        }
        let spoken = spoken, labels = labels, language = notesLanguage, participants = participants, guests = guests, userName = settings.userName
        let lines = labeledLines(room: labels.roomVoices), unnamed = labels.unnamed.subtracting(given.voices.keys)
        return { [weak self] in
            let work = Task { await spoken.finish(lines, unnamed: unnamed, participants: participants, guests: guests, userName: userName, language: language, using: assistant) }
            let limit = Task {
                try await Task.sleep(for: .seconds(20))
                work.cancel()
                spoken.cancel()
            }
            await work.value
            limit.cancel()
            // Another call may have started meanwhile; it has its own names.
            guard let self, callID == id, var call = library.call(id) else { return }
            spokenNames = spoken.names
            updateNames()
            shareNames()
            for i in call.transcript.indices {
                call.transcript[i].name = speakerNames[call.transcript[i].id]
                if microphoneOnly { call.transcript[i].isMe = call.transcript[i].name == nil }
            }
            library.save(call)
        }
    }

    /// Not from the microphone alone at first, where the one heard most may be anyone. What is known gets better.
    private func learnMyVoice() {
        guard settings.tellsVoicesApart, !microphoneOnly || myVoice != nil, let learned = MyVoice.learned(from: voices(.me), known: myVoice), learned != myVoice else { return }
        try? learned.save(to: myVoiceFile)
    }

    func forgetMyVoice() {
        try? FileManager.default.removeItem(at: myVoiceFile)
        myVoice = nil
    }
    var knowsMyVoice: Bool { myVoice != nil || FileManager.default.fileExists(atPath: myVoiceFile.path) }

    /// Everyone shown as `was`, in the call going on or a saved one.
    func rename(_ was: String, to name: String, in id: UUID) {
        let name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty, name != was, !isReserved(name) else { return }
        if id == callID {
            let labels = labels, shown = speakerNames
            if given.rename(was == GivenNames.them ? nil : was, to: name, lines: labels.lines, found: foundNames, shown: shown, microphoneOnly: microphoneOnly) {
                updateNames()
                shareNames()
                Renaming.inText(was, to: name, of: Array(shown.values)).forEach { notes?.rename($0) }
                save()
            }
        }
        if id != callID || state == .idle { _ = library.renameSpeaker(id, was, to: name) }
    }

    // MARK: Files

    @ObservationIgnored private var beingRead = 0

    /// Why it can't be used, or nil.
    func addFile(_ name: String, pages: [String], isPaged: Bool, isMarkdown: Bool) async -> String? {
        guard files.count + beingRead < CallFile.maximumCount else {
            Usage.problem(.files, .tooMany)
            return "Only \(CallFile.maximumCount) files fit in one call."
        }
        beingRead += 1
        defer { beingRead -= 1 }
        let result = await Task.detached { Result { () throws(CallFile.Failure) in try CallFile(name: name, pages: pages, isPaged: isPaged, isMarkdown: isMarkdown) } }.value
        switch result {
        case .success(let read):
            files.append(read)
            notes?.files = files
            return nil
        case .failure(let failure):
            Usage.problem(.files, failure)
            return switch failure {
            case .unsupported: "Only PDF, Word (.docx), Markdown and text files can be read."
            case .tooBig: "This file is too long. The limit is 50 MB, or about 700 full pages of text."
            case .noText, .scanned: "There is no text in this file."
            case .locked: "This file needs a password."
            default: "This file can't be opened."
            }
        }
    }

    func removeFile(_ id: UUID) {
        files.removeAll { $0.id == id }
        notes?.files = files
    }
}
