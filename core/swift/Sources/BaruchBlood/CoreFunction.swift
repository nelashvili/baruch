import CBaruchCore
import Synchronization

/// A function of the core that keeps nothing between calls: all it needs goes in, and all that comes of it goes out. Any thread may call one.
///
/// Whoever calls it says how the old Swift does the same. That answers when the core fails, for this one call, so nothing is lost.
public struct CoreFunction: Sendable {
    typealias Call = @convention(c) (UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<UInt8>?, Int) -> Int64

    let name: StaticString
    let call: Call

    init(_ name: StaticString, _ call: @escaping Call) { (self.name, self.call) = (name, call) }

    /// `read` has to read all that `write`'s function gives. `room` is a guess at its bytes: with too little the work is done twice.
    public func ask<Answer, Failure>(room: Int = 1024, _ write: (inout Packer) -> Void, read: (inout Unpacker) throws -> Answer,
                                     orSwift swift: () throws(Failure) -> Answer) throws(Failure) -> Answer {
        guard usesBlood, Self.mode.isBlood else { return try swift() }
        do {
            let answer = try Self.ask(room: room, write, read) { call($0, $1, $2, $3) }
            Self.mode.count(failed: false)
            return answer
        } catch {
            logFailure(of: name, error)
            Self.mode.count(failed: true)
            return try swift()
        }
    }

    /// For what keeps a handle: nil when Swift has to answer. `onFailure` lets go of a handle that is no longer good. A text that is too much
    /// for the core is only for this one call.
    public static func keeping<Answer>(_ part: StaticString, _ work: () throws -> Answer, onFailure: () -> Void) -> Answer? {
        guard usesBlood, mode.isBlood else { return nil }
        do {
            if mode.isBroken { throw CoreError.unreadable }
            let answer = try work()
            mode.count(failed: false)
            return answer
        } catch CoreError.gaveUp {
            return nil
        } catch {
            logFailure(of: part, error)
            mode.count(failed: true)
            if !mode.isBroken { onFailure() }
            return nil
        }
    }

    /// The same for a function that needs more than the input, such as a handle.
    static func ask<Answer>(room: Int, _ write: (inout Packer) -> Void, _ read: (inout Unpacker) throws -> Answer,
                            _ call: (UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<UInt8>?, Int) -> Int64) throws -> Answer {
        if mode.isBroken { throw CoreError.unreadable }
        var input = Packer()
        write(&input)
        func attempt(_ room: Int) throws -> (needed: Int, answer: Answer?) {
            try withUnsafeTemporaryAllocation(of: UInt8.self, capacity: room) { out in
                let needed = Int(try input.bytes.withUnsafeBufferPointer { input in
                    try checked { call(input.baseAddress, input.count, out.baseAddress, out.count) }
                })
                guard needed >= 0 else { throw CoreError.unreadable }
                guard needed <= room else { return (needed, nil) }
                var output = Unpacker(UnsafeBufferPointer(rebasing: out[..<needed]))
                let answer = try read(&output)
                guard output.isDone else { throw CoreError.unreadable }
                return (needed, answer)
            }
        }
        let first = try attempt(room)
        if let answer = first.answer { return answer }
        guard let answer = try attempt(first.needed).answer else { throw CoreError.unreadable }
        return answer
    }

    /// For tests, which check both languages and what happens when the core fails.
    public static let mode = Mode()

    public final class Mode: Sendable {
        public enum Kind: Int, Sendable { case blood, swift, broken }
        private let kind = Atomic(0), answers = Atomic(0), failures = Atomic(0)

        /// For the whole process, so only in one of its own.
        public func set(_ new: Kind) { kind.store(new.rawValue, ordering: .relaxed) }
        /// How often the core answered, and how often it failed and Swift did.
        public var counts: (answers: Int, failures: Int) { (answers.load(ordering: .relaxed), failures.load(ordering: .relaxed)) }

        var isBlood: Bool { kind.load(ordering: .relaxed) != Kind.swift.rawValue }
        var isBroken: Bool { kind.load(ordering: .relaxed) == Kind.broken.rawValue }
        func count(failed: Bool) {
            if failed { failures.wrappingAdd(1, ordering: .relaxed) } else { answers.wrappingAdd(1, ordering: .relaxed) }
        }
    }
}

// Names of speakers: exports_names.blood.
extension CoreFunction {
    public static let nameWords = CoreFunction("names", baruch_names_words)
    public static let namesMatch = CoreFunction("names", baruch_names_match)
    public static let checkNames = CoreFunction("names", baruch_names_check)
    public static let displayNames = CoreFunction("names", baruch_names_display)
    public static let mayNameSomeone = CoreFunction("names", baruch_names_may_be_said)
    public static let nameGivenMost = CoreFunction("names", baruch_names_given_most)
    public static let rename = CoreFunction("renaming", baruch_rename)
    public static let labels = CoreFunction("speaker labels", baruch_labels)
    public static let clearTileName = CoreFunction("speaker labels", baruch_labels_clear_name)
    public static let isRoom = CoreFunction("speaker labels", baruch_labels_is_room)
    public static let renameGiven = CoreFunction("given names", baruch_given_rename)
    public static let applyGiven = CoreFunction("given names", baruch_given_apply)
}

// Prompts and replies: exports_words.blood.
extension CoreFunction {
    public static let prompt = CoreFunction("prompts", baruch_prompt)
    public static let callWords = CoreFunction("prompts", baruch_call_words)
    public static let memoryLength = CoreFunction("memory", baruch_memory_length)
    public static let updateMemory = CoreFunction("memory", baruch_memory_update)
    public static let wordCount = CoreFunction("replies", baruch_word_count)
    public static let hints = CoreFunction("replies", baruch_hints)
    public static let correct = CoreFunction("replies", baruch_correct)
    public static let isHeard = CoreFunction("replies", baruch_is_heard)
    public static let translation = CoreFunction("replies", baruch_translation)
    public static let translationSaysMore = CoreFunction("replies", baruch_translation_says_more)
    public static let withBriefing = CoreFunction("replies", baruch_with_briefing)
    public static let briefing = CoreFunction("replies", baruch_briefing)
    public static let findJSON = CoreFunction("replies", baruch_find_json)
}

// Tech words: exports_jargon.blood. `BloodJargon` has the one with a handle.
extension CoreFunction {
    static let jargonNext = CoreFunction("tech words", baruch_jargon_next)
    static let jargonPutRight = CoreFunction("tech words", baruch_jargon_put_right)
}

// Lookups: exports_facts.blood.
extension CoreFunction {
    public static let facts = CoreFunction("lookups", baruch_facts)
    public static let factsFromFiles = CoreFunction("lookups", baruch_facts_from_files)
    public static let factIsCovered = CoreFunction("lookups", baruch_fact_is_covered)
    public static let isSameQuery = CoreFunction("lookups", baruch_is_same_query)
    public static let oneLine = CoreFunction("lookups", baruch_one_line)
    public static let isPrivate = CoreFunction("lookups", baruch_is_private)
    public static let unseen = CoreFunction("lookups", baruch_unseen)
    public static let isRightForWeb = CoreFunction("lookups", baruch_is_right_for_web)
    // exports_lookups.blood.
    public static let lookupsStep = CoreFunction("lookups", baruch_lookups_step)
    public static let lookupsNewCount = CoreFunction("lookups", baruch_lookups_new_count)
    public static let topicsStep = CoreFunction("lookups", baruch_topics_step)
    public static let freshFacts = CoreFunction("lookups", baruch_cards_fresh)
    public static let factsLeft = CoreFunction("lookups", baruch_cards_left)
}

// The two translators: exports_translations.blood.
extension CoreFunction {
    public static let translationsStep = CoreFunction("translation", baruch_translations_step)
    public static let restsFailed = CoreFunction("translation", baruch_rests_failed)
}

// Models, limits and pauses: exports_requests.blood.
extension CoreFunction {
    public static let limitMessage = CoreFunction("limits", baruch_limit_message)
    public static let limitPhraseInWords = CoreFunction("limits", baruch_limit_phrase_in_words)
    public static let limitPhrase = CoreFunction("limits", baruch_limit_phrase)
    public static let limitRefuses = CoreFunction("limits", baruch_limit_refuses)
    public static let limitIn = CoreFunction("limits", baruch_limit_in)
    public static let failureReason = CoreFunction("limits", baruch_failure_reason)
    public static let beginRequest = CoreFunction("pauses", baruch_pauses_begin)
    public static let endRequest = CoreFunction("pauses", baruch_pauses_end)
    public static let requestEnding = CoreFunction("pauses", baruch_pauses_ending)
    public static let briefingNext = CoreFunction("briefing", baruch_briefing_next)
    public static let isPaused = CoreFunction("pauses", baruch_pauses_is_paused)
    public static let shownPause = CoreFunction("pauses", baruch_pauses_shown)
    public static let modelFamily = CoreFunction("models", baruch_model_family)
    public static let newestModels = CoreFunction("models", baruch_models_newest)
    public static let pickModel = CoreFunction("models", baruch_models_pick)
    public static let chooseModel = CoreFunction("models", baruch_models_choose)
    public static let agyModels = CoreFunction("models", baruch_models_agy)
}

// What is told about how Baruch is used: exports_usage.blood.
extension CoreFunction {
    public static let usageStep = CoreFunction("usage", baruch_usage_step)
    public static let usageCall = CoreFunction("usage", baruch_usage_call)
    public static let usageProblem = CoreFunction("usage", baruch_usage_problem)
}

// Saved calls: exports_calls.blood.
extension CoreFunction {
    public static let readable = CoreFunction("saved calls", baruch_call_readable)
    public static let findInCall = CoreFunction("saved calls", baruch_call_find)
    public static let namesInText = CoreFunction("saved calls", baruch_call_names_in_text)
    public static let markdown = CoreFunction("saved calls", baruch_call_markdown)
    public static let withoutLinks = CoreFunction("saved calls", baruch_call_without_links)
    public static let plainText = CoreFunction("saved calls", baruch_call_plain_text)
    public static let html = CoreFunction("saved calls", baruch_call_html)
    public static let email = CoreFunction("saved calls", baruch_call_email)
    public static let callFileName = CoreFunction("saved calls", baruch_call_file_name)
    public static let earlierCall = CoreFunction("saved calls", baruch_call_described)
}

// The files of a call: exports_files.blood. `BloodFileIndex` has the ones with a handle.
extension CoreFunction {
    public static let fileParts = CoreFunction("files", baruch_file_parts)
    public static let fileWords = CoreFunction("files", baruch_file_words)
    public static let fileSearchWords = CoreFunction("files", baruch_file_search_words)
    public static let fileForms = CoreFunction("files", baruch_file_forms)
    public static let chooseParts = CoreFunction("files", baruch_file_choose)
}
