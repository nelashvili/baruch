import BaruchBlood
@testable import BaruchKit
import BaruchNotes
import Foundation
import Testing

/// Holds what is shown, found and shared of saved calls in Blood to the Swift it was ported from, on made-up calls.
@Suite struct SavedCallInBothLanguages {
    /// In a process of its own and one after the other: together they would keep the other tests, some of which wait fixed times, from running.
    @Test func bothLanguagesAgree() async {
        await #expect(processExitsWith: .success) {
            let all = SavedCallInBothLanguages()
            all.callsAreTheSame()
            all.searchFindsTheSame()
        }
    }

    /// All of them with THOROUGH=1.
    static func rounds(_ count: Int) -> Int { ProcessInfo.processInfo.environment["THOROUGH"] == nil ? count / 20 : count }

    private static let pieces = ["Maya", "maya", "the plan", " ", " ", " ", "\n", "\n- ", "\r\n", "- ", "](", "][", "]:", "[[", "<", ">", "&", "é", "e\u{301}", "É", "Straße", "SS", "İ", "i", "שלום", "שָׁלוֹם", "ﬁ", "fi", "Σ", "ς", "👍🏽", "👍", "ä", "a",
                                 "fern way", "Fern Way", "ㅎ", "한", "は", "ば", " · ", "Speaker 2", "/", ":", "\u{2028}", "ñ", "ø", "ŉ", "ё", "е", "1", "٣", String(repeating: "long words ", count: 30)]

    private static func text(_ random: inout some RandomNumberGenerator, _ most: Int = 8) -> String { (0..<Int.random(in: 0...most, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined() }
    private static func texts(_ random: inout some RandomNumberGenerator) -> [String] { (0..<Int.random(in: 0...2, using: &random)).map { _ in text(&random) } }

    private static func call(_ random: inout some RandomNumberGenerator) -> SavedCall {
        var call = SavedCall(id: UUID(), title: text(&random), appName: "Zoom", began: Date(timeIntervalSinceReferenceDate: 800_000_000), duration: 600, isHebrew: Bool.random(using: &random))
        call.language = [nil, .english, .hebrew, .german, .japanese].randomElement(using: &random)!
        (call.userName, call.participants, call.background, call.files) = (["", "Noa"].randomElement(using: &random)!, texts(&random), text(&random), Bool.random(using: &random) ? texts(&random) : nil)
        var time = call.began
        call.transcript = (0..<Int.random(in: 0...8, using: &random)).map { _ in
            time += [0, 1, 11.999, 12, -3].randomElement(using: &random)!
            return .init(id: UUID(), isMe: Int.random(in: 0..<3, using: &random) == 0, time: time, text: text(&random), name: [nil, "Maya", "é", "e\u{301}"].randomElement(using: &random)!, translation: Int.random(in: 0..<3, using: &random) == 0 ? text(&random) : nil)
        }
        call.notes = .init(summary: text(&random), decisions: texts(&random), followUps: texts(&random))
        if Bool.random(using: &random) {
            call.final = .init(summary: text(&random), decisions: texts(&random), actionItems: texts(&random).map { .init(task: $0, owner: [nil, "Me", "אני", "Maya"].randomElement(using: &random)!, due: [nil, "Friday"].randomElement(using: &random)!) },
                               corrections: Bool.random(using: &random) ? [.init(heard: "fern way", meant: "Fernway"), .init(heard: "maya", meant: "Maja")] : nil)
        }
        if Bool.random(using: &random) { call.lookups = texts(&random).map { .init(id: UUID(), time: time, query: $0, isWeb: true, facts: [.init(text: $0, source: "x")]) } }
        return call
    }

    private static func same(_ a: String?, _ b: String?) -> Bool { a.map { Array($0.utf8) } == b.map { Array($0.utf8) } }

    func callsAreTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<Self.rounds(3_000) {
            let call = Self.call(&random)
            let (blood, swift) = (call.readable, call.readableInSwift)
            #expect(blood == swift && zip(blood, swift).allSatisfy { Self.same($0.text, $1.text) && Self.same($0.translation, $1.translation) }, "\(call)")
            #expect(Self.same(call.markdown, call.markdownInSwift), "\(call)")
            #expect(Self.same(call.plainText, call.plainTextInSwift), "\(call)")
            #expect(Self.same(call.html, call.htmlInSwift), "\(call)")
            #expect(Self.same(call.email?.absoluteString, SavedCall.emailInSwift(call.title, call.signedText)), "\(call)")
            #expect(Self.same(SavedCall.fileName(call.title, call.began), SavedCall.fileNameInSwift(call.title, "2026-05-09")), "\(call.title.debugDescription)")
        }
    }

    func searchFindsTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<Self.rounds(20_000) {
            var call = SavedCall(id: UUID(), title: "", appName: "Zoom", began: Date(timeIntervalSinceReferenceDate: 0), duration: 0, isHebrew: false)
            (call.background, call.participants) = (Self.text(&random), Self.texts(&random))
            // Foundation takes ﬁ at the end of a query for any f, and ß for any s. Blood wants all of it.
            var query = Self.text(&random, 2)
            while query.hasSuffix("ﬁ") || query.hasSuffix("ŉ") { query.removeLast() }
            #expect(Self.same(call.match(query), call.matchInSwift(query)), "\(query.debugDescription) in \(call.background.debugDescription) \(call.participants)")
        }
    }
}
