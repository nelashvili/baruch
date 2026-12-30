import BaruchBlood
import Foundation
import Synchronization

/// The files of a call, and what of them goes with a request.
struct CallFiles: Sendable {
    var files: [CallFile] = []
    var isEmpty: Bool { files.isEmpty }

    /// One part, with where it is from.
    struct Excerpt: Sendable { let file: UUID, source, text: String }

    /// For a lookup: about 6,000 tokens in English and twice that in Hebrew.
    static let lookupLength = 24_000
    /// For a live answer, which must not take longer for it.
    static let answerLength = 6_000

    /// Everything if it fits. Otherwise the parts that match the words best, in the order they are in the files, and with
    /// `fills` whatever still fits from the start of each file, where it says what it is.
    func excerpts(for given: String, length: Int, fills: Bool) -> [Excerpt] {
        let words = CoreFunction.fileSearchWords.ask { $0.put(given) } read: { try $0.texts() } orSwift: { FileIndexInSwift.words(given).filter { $0.count > 1 || $0.contains(where: \.isNumber) } }
        let chosen = CoreFunction.chooseParts.ask(room: 4096) {
            $0.put(files) { $0.put($1.parts) { $0.put(count: $1.length) } }
            $0.put(files) {
                $0.put($1.index.scores(words)) {
                    $0.put(count: $1.key)
                    $0.put($1.value)
                }
            }
            $0.put(length)
            $0.put(fills)
        } read: {
            try $0.list {
                let file = try $0.count(), part = try $0.count()
                guard files.indices.contains(file), files[file].parts.indices.contains(part) else { throw CoreError.unreadable }
                return (file: file, part: part)
            }
        } orSwift: { chosenInSwift(for: given, length: length, fills: fills) }
        return chosen.map { Excerpt(file: files[$0.file].id, source: files[$0.file].source(of: $0.part), text: files[$0.file].parts[$0.part].text) }
    }

    /// Whether a line touches on a file: it names it, or has several telling words that one part of it has too.
    func isTouched(by line: String) -> Bool {
        files.contains { file in file.index.ask { try $0.isTouched(name: file.stem, by: line) } orSwift: { _ in file.isTouchedInSwift(by: line) } }
    }

    /// For the choice of where to look: the names, and which words of the talk itself are in each file. Nothing else from
    /// inside a file is in it, because whatever that choice sees could end up in a web search.
    func overview(talk: [String]) -> String {
        files.map { file in
            file.index.ask { try $0.overview(name: file.name, pages: file.pages, language: file.language, talk: talk) } orSwift: { _ in file.overviewInSwift(talk: talk) }
        }.joined(separator: "\n")
    }
}

/// Which words are in which part, to find the parts that matter without asking anyone. The rules are in files.blood.
struct FileIndex: Sendable {
    private final class Kept: Sendable {
        /// Nil once it failed.
        let blood: Mutex<BloodFileIndex?>
        let swift: Mutex<FileIndexInSwift?> = Mutex(nil)
        init(_ blood: BloodFileIndex?) { self.blood = Mutex(blood) }
    }
    private let kept: Kept
    /// Asked for again only if the core fails.
    private let texts: @Sendable () -> [String]

    init(_ texts: @escaping @Sendable () -> [String]) {
        self.texts = texts
        kept = Kept(CoreFunction.keeping("files") { try BloodFileIndex(texts()) } onFailure: {})
    }

    var inSwift: FileIndexInSwift {
        kept.swift.withLock { index in
            let made = index ?? FileIndexInSwift(texts())
            index = made
            return made
        }
    }

    func ask<Answer>(_ blood: (BloodFileIndex) throws -> Answer, orSwift swift: (FileIndexInSwift) -> Answer) -> Answer {
        if let index = kept.blood.withLock({ $0 }), let answer = CoreFunction.keeping("files", { try blood(index) }, onFailure: { kept.blood.withLock { $0 = nil } }) { return answer }
        return swift(inSwift)
    }

    /// How much each part has of the words, rare ones counting most. Only the parts that have any.
    func scores(_ words: [String]) -> [Int: Double] {
        ask { Dictionary(uniqueKeysWithValues: try $0.scores(words).map { ($0.part, $0.score) }) } orSwift: { $0.scores(words) }
    }

    /// Whether the word says something about this file: it is in it, but not all over it.
    func isTelling(_ word: String) -> Bool { ask { try $0.isTelling(word) } orSwift: { $0.isTelling(word) } }

    /// The most telling words that one part has together.
    func together(_ words: Set<String>) -> Int { ask { try $0.together(Array(words)) } orSwift: { $0.together(words) } }

    static func words(_ text: String) -> [String] {
        CoreFunction.fileWords.ask(room: 2 * text.utf8.count + 64) { $0.put(text) } read: { try $0.texts() } orSwift: { FileIndexInSwift.words(text) }
    }

    /// The word without its ending, and for Hebrew also without the letters for "and", "the", "in", "to" and such in front.
    static func forms(_ word: String) -> [String] {
        CoreFunction.fileForms.ask { $0.put(word) } read: { try $0.texts() } orSwift: { FileIndexInSwift.forms(word) }
    }
}
