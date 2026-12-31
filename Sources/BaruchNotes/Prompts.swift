import BaruchBlood
import Foundation

/// The wording sent to the AI: prompt_texts.blood has the instructions, which are fixed text, and prompts.blood puts everything from the call
/// in the prompt, marked as data. Times are written here, because they go by the time zone and the calendar of the device.
enum Prompts {
    /// What the model says for something that asks nothing.
    static let skip = "[skip]"
    static let done = "[done]"
    static let nothingFound = "[nothing]"
    static let rightForWeb = "WEB: yes"

    /// In the order of `Request` in prompts.blood.
    private enum Request: Int {
        case notesInstructions, answerInstructions, hintsInstructions, summaryInstructions, briefingInstructions, lookupInstructions, matterInstructions,
             sideAgentInstructions, filesInstructions, accountsInstructions, webInstructions, speakerInstructions, translationInstructions,
             notesSchema, summarySchema, speakerSchema,
             notes, answer, hints, summary, briefing, lookup, matter, sideAgent, files, accounts, web, speakers, translation,
             jargonInstructions, jargon
    }

    private static func write(_ request: Request, _ fields: (inout Packer) -> Void = { _ in }, orSwift swift: () -> String) -> String {
        CoreFunction.prompt.ask(room: 16_384) {
            $0.put(count: request.rawValue)
            fields(&$0)
        } read: { try $0.text() } orSwift: { swift() }
    }

    // MARK: Tech words

    /// There is no Swift for these. Empty if the core fails, and then nobody is asked.
    static func jargonInstructions() -> String { write(.jargonInstructions, orSwift: { "" }) }

    static func jargonPrompt(before: [String], new: [String]) -> String {
        write(.jargon) {
            $0.put(before) { $0.put($1) }
            $0.put(new) { $0.put($1) }
        } orSwift: { "" }
    }

    // MARK: Instructions

    static func notesInstructions(_ language: NotesLanguage, spoken: NotesLanguage, microphoneOnly: Bool) -> String {
        write(.notesInstructions) {
            $0.put(language)
            $0.put(spoken)
            $0.put(microphoneOnly: microphoneOnly)
        } orSwift: { PromptsInSwift.notesInstructions(language, spoken: spoken, microphoneOnly: microphoneOnly) }
    }

    static func answerInstructions(_ language: NotesLanguage, microphoneOnly: Bool) -> String {
        write(.answerInstructions) {
            $0.put(language)
            $0.put(microphoneOnly: microphoneOnly)
        } orSwift: { PromptsInSwift.answerInstructions(language, microphoneOnly: microphoneOnly) }
    }

    static func hintsInstructions(_ language: NotesLanguage, microphoneOnly: Bool) -> String {
        write(.hintsInstructions) {
            $0.put(language)
            $0.put(microphoneOnly: microphoneOnly)
        } orSwift: { PromptsInSwift.hintsInstructions(language, microphoneOnly: microphoneOnly) }
    }

    static func summaryInstructions(_ language: NotesLanguage, microphoneOnly: Bool) -> String {
        write(.summaryInstructions) {
            $0.put(language)
            $0.put(microphoneOnly: microphoneOnly)
        } orSwift: { PromptsInSwift.summaryInstructions(language, microphoneOnly: microphoneOnly) }
    }

    static func briefingInstructions(_ language: NotesLanguage) -> String {
        write(.briefingInstructions) { $0.put(language) } orSwift: { PromptsInSwift.briefingInstructions(language) }
    }

    static func lookupInstructions(_ kinds: [LookupKind], microphoneOnly: Bool) -> String {
        write(.lookupInstructions) {
            $0.put(kinds) { $0.put($1) }
            $0.put(microphoneOnly: microphoneOnly)
        } orSwift: { PromptsInSwift.lookupInstructions(kinds, microphoneOnly: microphoneOnly) }
    }

    /// `matterPrompt` has only what is new, so the reply carries the rest over to the next one.
    static func matterInstructions(searchesWeb: Bool, microphoneOnly: Bool) -> String {
        write(.matterInstructions) {
            $0.put(searchesWeb)
            $0.put(microphoneOnly: microphoneOnly)
        } orSwift: { PromptsInSwift.matterInstructions(searchesWeb: searchesWeb, microphoneOnly: microphoneOnly) }
    }

    static func sideAgentInstructions(_ language: NotesLanguage) -> String {
        write(.sideAgentInstructions) { $0.put(language) } orSwift: { PromptsInSwift.sideAgentInstructions(language) }
    }

    static func filesInstructions(_ language: NotesLanguage) -> String {
        write(.filesInstructions) { $0.put(language) } orSwift: { PromptsInSwift.filesInstructions(language) }
    }

    static func accountsInstructions(_ language: NotesLanguage) -> String {
        write(.accountsInstructions) { $0.put(language) } orSwift: { PromptsInSwift.accountsInstructions(language) }
    }

    static func webInstructions(_ language: NotesLanguage, now: Date = Date()) -> String {
        write(.webInstructions) {
            $0.put(language)
            $0.put(now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()))
        } orSwift: { PromptsInSwift.webInstructions(language, now: now) }
    }

    /// The same for every language.
    static func speakerInstructions(_ language: NotesLanguage) -> String {
        write(.speakerInstructions) { PromptsInSwift.speakerInstructions(language) }
    }

    static func translationInstructions(from: NotesLanguage, to: NotesLanguage) -> String {
        write(.translationInstructions) {
            $0.put(from)
            $0.put(to)
        } orSwift: { PromptsInSwift.translationInstructions(from: from, to: to) }
    }

    static var notesSchema: String { write(.notesSchema) { PromptsInSwift.notesSchema } }
    static var summarySchema: String { write(.summarySchema) { PromptsInSwift.summarySchema } }
    static var speakerSchema: String { write(.speakerSchema) { PromptsInSwift.speakerSchema } }

    // MARK: Prompts

    static func notesPrompt(background: String, userName: String, participants: [String], previous: LiveNotes, memory: CallMemory, context: [TranscriptLine],
                            new: [TranscriptLine], slide: Slide?) -> String {
        write(.notes) {
            $0.put(userName: userName, participants: participants, background: background)
            $0.put(previous)
            $0.put(memory.facts)
            $0.put(context)
            $0.put(new)
            $0.put(slide?.text ?? "")
        } orSwift: {
            PromptsInSwift.notesPrompt(background: background, userName: userName, participants: participants, previous: previous, memory: memory, context: context, new: new, slide: slide)
        }
    }

    static func answerPrompt(background: String, notes: LiveNotes, memory: CallMemory, recent: [TranscriptLine], slide: Slide?,
                             question: String?, userName: String, participants: [String], detected: Bool, found: [Lookup.Fact] = [], files: [CallFiles.Excerpt] = []) -> String {
        write(.answer) {
            $0.put(userName: userName, participants: participants, background: background)
            $0.put(files: files, found: found, notes: notes, memory: memory, recent: recent, slide: slide, question: question)
            $0.put(detected)
        } orSwift: {
            PromptsInSwift.answerPrompt(background: background, notes: notes, memory: memory, recent: recent, slide: slide, question: question,
                                        userName: userName, participants: participants, detected: detected, found: found, files: files)
        }
    }

    static func hintsPrompt(background: String, notes: LiveNotes, memory: CallMemory, recent: [TranscriptLine], slide: Slide?, question: String?,
                            userName: String, participants: [String], hints: String, found: [Lookup.Fact] = [], files: [CallFiles.Excerpt] = []) -> String {
        write(.hints) {
            $0.put(userName: userName, participants: participants, background: background)
            $0.put(files: files, found: found, notes: notes, memory: memory, recent: recent, slide: slide, question: question)
            $0.put(hints)
        } orSwift: {
            PromptsInSwift.hintsPrompt(background: background, notes: notes, memory: memory, recent: recent, slide: slide, question: question,
                                       userName: userName, participants: participants, hints: hints, found: found, files: files)
        }
    }

    static func summaryPrompt(background: String, userName: String, participants: [String], transcript lines: [TranscriptLine], slides: [String]) -> String {
        write(.summary) {
            $0.put(userName: userName, participants: participants, background: background)
            $0.put(lines)
            $0.put(slides)
        } orSwift: { PromptsInSwift.summaryPrompt(background: background, userName: userName, participants: participants, transcript: lines, slides: slides) }
    }

    static func briefingPrompt(now: Date, userName: String, participants: [String], meetingApp: String, meetingTitle: String, background: String) -> String {
        write(.briefing) {
            $0.put(clock(now))
            $0.put(userName: userName, participants: participants, background: background)
            $0.put(meetingApp)
            $0.put(meetingTitle)
        } orSwift: {
            PromptsInSwift.briefingPrompt(now: now, userName: userName, participants: participants, meetingApp: meetingApp, meetingTitle: meetingTitle, background: background)
        }
    }

    static func lookupPrompt(_ conversation: CallLookups.Conversation, files: String = "", earlier: [String], isRequested: Bool) -> String {
        write(.lookup) {
            $0.put(clock(Date()))
            $0.put(userName: conversation.userName, participants: conversation.participants, background: conversation.background)
            $0.put(files)
            $0.put(earlier)
            $0.put(conversation.earlier)
            $0.put(conversation.justSaid)
            $0.put(isRequested)
        } orSwift: { PromptsInSwift.lookupPrompt(conversation, files: files, earlier: earlier, isRequested: isRequested) }
    }

    static func matterPrompt(_ conversation: CallLookups.Conversation, soFar: String, new: [TranscriptLine], earlier: [String]) -> String {
        write(.matter) {
            $0.put(clock(Date()))
            $0.put(userName: conversation.userName, participants: conversation.participants, background: conversation.background)
            $0.put(earlier)
            $0.put(soFar)
            $0.put(new)
        } orSwift: { PromptsInSwift.matterPrompt(conversation, soFar: soFar, new: new, earlier: earlier) }
    }

    static func sideAgentPrompt(_ topic: MatterDecision.Topic, now: Date, userName: String, participants: [String], pastCalls: [String], shown: [String] = []) -> String {
        write(.sideAgent) {
            $0.put(clock(now))
            $0.put(userName)
            $0.put(participants)
            $0.put(pastCalls)
            $0.put(shown)
            $0.put(topic.query)
            $0.put(topic.wantsCV)
            $0.put(topic.web)
        } orSwift: { PromptsInSwift.sideAgentPrompt(topic, now: now, userName: userName, participants: participants, pastCalls: pastCalls, shown: shown) }
    }

    static func filesPrompt(_ query: String, _ excerpts: [CallFiles.Excerpt]) -> String {
        write(.files) {
            $0.put(query)
            $0.put(excerpts)
        } orSwift: { PromptsInSwift.filesPrompt(query, excerpts) }
    }

    static func accountsPrompt(_ query: String, now: Date, userName: String, participants: [String]) -> String {
        write(.accounts) {
            $0.put(clock(now))
            $0.put(userName)
            $0.put(participants)
            $0.put(query)
        } orSwift: { PromptsInSwift.accountsPrompt(query, now: now, userName: userName, participants: participants) }
    }

    static func webPrompt(_ query: String) -> String { write(.web) { $0.put(query) } orSwift: { PromptsInSwift.webPrompt(query) } }

    static func speakerPrompt(userName: String, participants: [String], lines: [LabeledLine]) -> String {
        write(.speakers) {
            $0.put(userName)
            $0.put(participants)
            $0.put(lines) {
                $0.put($1.speaker)
                $0.put($1.text)
            }
        } orSwift: { PromptsInSwift.speakerPrompt(userName: userName, participants: participants, lines: lines) }
    }

    static func translationPrompt(_ text: String, to: NotesLanguage) -> String {
        write(.translation) {
            $0.put(text)
            $0.put(to)
        } orSwift: { PromptsInSwift.translationPrompt(text, to: to) }
    }

    private static func clock(_ time: Date) -> String {
        time.formatted(Date.ISO8601FormatStyle(timeZone: .current)) + " (" + TimeZone.current.identifier + ")"
    }
}

extension Packer {
    /// In the order of `Language` in prompt_texts.blood.
    package mutating func put(_ language: NotesLanguage) {
        let place = switch language {
        case .english: 0
        case .hebrew: 1
        case .german: 2
        case .french: 3
        case .spanish: 4
        case .russian: 5
        case .portuguese: 6
        case .japanese: 7
        case .korean: 8
        case .chinese: 9
        case .simplifiedChinese: 10
        case .italian: 11
        }
        put(count: place)
    }

    package mutating func put(_ kind: LookupKind) {
        let place = switch kind {
        case .files: 0
        case .accounts: 1
        case .web: 2
        }
        put(count: place)
    }

    fileprivate mutating func put(microphoneOnly: Bool) {
        put(microphoneOnly)
        put(TranscriptLine.someone)
    }

    fileprivate mutating func put(userName: String, participants: [String], background: String) {
        put(userName)
        put(participants)
        put(background)
    }

    fileprivate mutating func put(files: [CallFiles.Excerpt], found: [Lookup.Fact], notes: LiveNotes, memory: CallMemory, recent: [TranscriptLine], slide: Slide?, question: String?) {
        put(files)
        put(found) {
            $0.put($1.text)
            $0.put($1.source)
        }
        put(notes)
        put(memory.facts)
        put(recent)
        put(slide?.text ?? "")
        put(question)
    }

    fileprivate mutating func put(_ excerpts: [CallFiles.Excerpt]) {
        put(excerpts) {
            $0.put($1.text)
            $0.put($1.source)
        }
    }

    fileprivate mutating func put(_ notes: LiveNotes) {
        put(notes.summary)
        put(notes.decisions)
        put(notes.followUps)
    }

    fileprivate mutating func put(_ lines: some Collection<TranscriptLine>) {
        let time = Date.VerbatimFormatStyle.lineTime
        put(lines) {
            $0.put($1.time.formatted(time))
            $0.put(count: $1.speaker == .me ? 0 : 1)
            $0.put($1.name)
            $0.put($1.text)
        }
    }
}

extension Date.VerbatimFormatStyle {
    fileprivate static var lineTime: Self {
        .init(format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)", timeZone: .current, calendar: .current)
    }
}
