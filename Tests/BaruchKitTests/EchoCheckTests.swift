import BaruchBlood
import BaruchCore
import BaruchNotes
import CBaruchCore
import Foundation
import Testing
@testable import BaruchKit

/// When the user's lines are handed on. The rule itself is tested in Blood (echo_tests.blood).
@MainActor struct EchoCheckTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-tests-\(UUID().uuidString)")

    /// A call read in Hebrew, so that what is handed on gets to the translator, with 20 seconds of sound until now.
    /// The other side is heard until `quietFor` seconds ago.
    private func call(quietFor: Double?, _ echoes: EchoCheck = EchoCheck()) -> (session: CallSession, translator: FakeTranslator) {
        let translator = FakeTranslator()
        let session = CallSession(library: CallLibrary(store: FolderStore(folder: folder)) { throw ClaudeError.notInstalled }, translator: translator)
        (session.takesNotes, session.languageChoice, session.echoes) = (false, .hebrew, echoes)
        session.beginCall()
        let now = Date()
        for i in 0..<200 {
            let ago = Double(199 - i) / 10
            echoes.heard(.me, seconds: 0.1, level: 0.1, at: now - ago)
            if let quietFor { echoes.heard(.them, seconds: 0.1, level: ago > quietFor ? 0.05 : 0, at: now - ago) }
        }
        return (session, translator)
    }

    private func say(_ text: String, from: Double, to: Double, _ speaker: Speaker = .me, in session: CallSession) {
        session.apply(.init(text: text, isFinal: true, began: Date() - from, ended: Date() - to, language: .english), from: speaker)
    }

    @Test func aLineSaidWhileTheOtherSideWasSilentGoesOnAtOnce() async throws {
        let (session, translator) = call(quietFor: 10)
        say("We can start on Monday.", from: 3, to: 1, in: session)
        // Far less than the whole wait, which `anyDoubtKeepsTheWholeWait` shows to be more than 2.5 seconds.
        for _ in 0..<60 where await translator.asked.isEmpty { try await Task.sleep(for: .milliseconds(25)) }
        #expect(await translator.asked == (usesBlood && EchoCheck.isOn ? ["We can start on Monday."] : []))
        await session.stop()
    }

    /// Their sound during it, no times, none of their sound known, or a core that failed.
    @Test(arguments: ["sound", "no times", "unknown", "failed", "off"]) func anyDoubtKeepsTheWholeWait(why: String) async throws {
        let echoes = why == "failed" ? EchoCheck(try Trapping()) : why == "off" ? EchoCheck(nil) : EchoCheck()
        let (session, translator) = call(quietFor: why == "sound" ? 2 : why == "unknown" ? nil : 10, echoes)
        #expect(echoes.isOnBlood == (usesBlood && EchoCheck.isOn && why != "failed" && why != "off"))
        if why == "no times" {
            session.apply(.init(text: "We can start on Monday.", isFinal: true, began: nil, language: .english), from: .me)
        } else { say("We can start on Monday.", from: 3, to: 1, in: session) }
        try await Task.sleep(for: .milliseconds(2500))
        #expect(await translator.asked == [])
        try await Task.sleep(for: .milliseconds(1500))
        #expect(await translator.asked == ["We can start on Monday."])
        await session.stop()
    }

    @Test func anEchoIsStillDroppedWhileItWaits() async throws {
        let (session, translator) = call(quietFor: 1)
        say("Assume the users are spread across the globe.", from: 3, to: 1, in: session)
        #expect(session.lines.count == 1)
        say("Assume the users are spread across the globe.", from: 3.1, to: 1.1, .them, in: session)
        #expect(session.lines.map(\.speaker) == [.them])
        try await Task.sleep(for: .milliseconds(3300))
        // With all tests at once, the other side's line can take longer than that to get there.
        for _ in 0..<200 where await translator.asked.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(session.lines.map(\.speaker) == [.them])
        let asked = await translator.asked
        #expect(asked == ["Assume the users are spread across the globe."])
        await session.stop()
    }

    @Test func theRestOfTheirSoundIsWaitedForNotTheWholeTime() throws {
        let echoes = EchoCheck(), now = Date()
        guard echoes.isOnBlood else { return }
        for i in 0..<100 { for side in [Speaker.me, .them] { echoes.heard(side, seconds: 0.1, level: 0, at: now - Double(99 - i) / 10) } }
        guard case .askAgain(let date) = echoes.verdict(spoken: now - 2...now - 0.1, finished: now, now: now) else { Issue.record("handed on"); return }
        #expect(date.timeIntervalSince(now) < 1)
    }

    private final class Trapping: BloodEchoes {
        override func heard(isThem: Bool, _ time: ClosedRange<Double>, level: Float) throws {
            // A real one: the core refuses a text that is nowhere but isn't empty.
            _ = try checked { baruch_questions_find(0, nil, 5, false, nil, 0, nil, 0) }
        }
    }
}
