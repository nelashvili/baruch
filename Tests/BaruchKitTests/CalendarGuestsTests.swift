@testable import BaruchCore
@testable import BaruchNotes
@testable import BaruchUI
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// The user's own calendar is never read here. CalendarGuestsTest.kt has the same cases for Android.
@MainActor
final class CalendarGuestsTests {
    typealias Event = CalendarGuests.Event
    typealias Guest = Event.Guest

    private let suite = "baruch-calendar-\(UUID().uuidString)"
    private let defaults: UserDefaults
    init() { defaults = UserDefaults(suiteName: suite)! }
    isolated deinit { defaults.removePersistentDomain(forName: suite) }

    // MARK: Which meeting, and whose names

    nonisolated private static let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func event(_ guests: [Guest] = [Guest(name: "Noa", isUser: true), Guest(name: "Dana Levi")], id: String = "1", from: Double = -10, to: Double = 20, text: String = "") -> Event {
        Event(id: id, starts: Self.now.addingTimeInterval(from * 60), ends: Self.now.addingTimeInterval(to * 60), text: text, guests: guests)
    }

    private func names(_ events: Event..., app: String? = "us.zoom.xos") -> [String] { CalendarGuests.names(in: events, at: Self.now, app: app, userName: "Noa Katz") }

    @Test func onlyAMeetingThatIsOn() {
        #expect(names(event()) == ["Dana Levi"] && names() == [])
        #expect(names(event(from: 4, to: 30)) == ["Dana Levi"] && names(event(from: 6, to: 30)) == [])
        #expect(names(event(from: -30, to: 0)) == [])
        var other = event()
        other.isAllDay = true
        #expect(names(other) == [])
        other = event()
        other.isCancelled = true
        #expect(names(other) == [])
    }

    @Test func onlyAMeetingOfTheUser() {
        #expect(names(event([Guest(name: "Dana Levi"), Guest(name: "Tom")])) == [])
        #expect(names(event([Guest(name: "Noa", isUser: true, hasDeclined: true), Guest(name: "Dana Levi")])) == [])
        #expect(names(event([Guest(name: "Noa", isUser: true)])) == [] && names(event([])) == [])
    }

    @Test func ofSeveralOnlyTheOneWithTheLink() {
        let tom = [Guest(name: "", isUser: true), Guest(name: "Tom")], zoom = "Join: https://acme.zoom.us/j/123", meet = "https://meet.google.com/abc-defg-hij"
        #expect(names(event(), event(tom, id: "2")) == [])
        #expect(names(event(), event(tom, id: "2", text: zoom)) == ["Tom"])
        #expect(names(event(text: zoom), event(tom, id: "2", text: zoom)) == [])
        #expect(names(event(text: meet), event(tom, id: "2")) == ["Tom"])  // The other one isn't in Zoom.
        #expect(names(event(text: meet)) == [] && names(event(text: meet), app: "com.google.Chrome") == ["Dana Levi"] && names(event(text: zoom), app: "net.whatsapp.WhatsApp") == [])
        #expect(names(event(text: "https://teams.microsoft.com/l/meetup-join/1"), app: "com.microsoft.teams2") == ["Dana Levi"])
        #expect(names(event(), event(tom, id: "2", text: zoom), app: nil) == [] && names(event(text: zoom), app: nil) == ["Dana Levi"])
        // The same one in two calendars.
        #expect(names(event(), event()) == ["Dana Levi"])
    }

    @Test func onlyPeopleWhoMayComeAndHaveAName() {
        #expect(names(event([Guest(name: "Noa", isUser: true), Guest(name: "Levi, Dana (Acme)"), Guest(name: "Board Room", isPerson: false), Guest(name: "Tom", hasDeclined: true), Guest(name: "rafi@example.com"),
                             Guest(name: ""), Guest(name: "noa  katz"), Guest(name: "דנה  כהן"), Guest(name: "דנה כהן"), Guest(name: "Maya | Acme")])) == ["Dana Levi", "דנה כהן", "Maya"])
        let many = (1...30).map { Guest(name: "Guest \($0)") }, me = Guest(name: "", isUser: true)
        #expect(names(event([me] + many)).count == 30 && names(event([me] + many + [Guest(name: "One more")])) == [])
    }

    // MARK: In a call

    private final class AI: Sendable {
        let asked = Mutex<[String]>([])
        func assistant(_ reply: String) -> any Assistant {
            ScriptedAssistant { request in
                self.asked.withLock { $0.append(request.prompt) }
                return AsyncThrowingStream { $0.yield(request.jsonSchema == nil ? "Yes." : reply); $0.finish() }
            }
        }
    }

    private final class Calendar: Sendable {
        let state = Mutex<(permission: CalendarAccess.Permission, allows: Bool, asked: Int, read: Int)>((.notAsked, true, 0, 0))
        var access: CalendarAccess {
            CalendarAccess(permission: { self.state.withLock { $0.permission } }, ask: {
                self.state.withLock { $0.asked += 1; $0.permission = $0.allows ? .given : .denied; return $0.allows }
            }, events: { time in
                self.state.withLock { $0.read += 1 }
                return [Event(id: "1", starts: time.addingTimeInterval(-60), ends: time.addingTimeInterval(600), guests: [Guest(name: "", isUser: true), Guest(name: "Gila Quillfeather")])]
            })
        }
    }

    private let ai = AI(), calendar = Calendar()
    private func make() -> AppModel {
        let library = CallLibrary(store: nil) { [ai] in ai.assistant(#"{"title":"T","summary":"S","decisions":[],"followUps":[],"actionItems":[],"corrections":[]}"#) }
        let model = AppModel(session: CallSession(library: library, translator: FakeTranslator()), library: library, defaults: defaults)
        model.calendar = calendar.access
        return model
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    @Test func theSwitchAsksOnceAndStaysOffWhenRefused() async {
        var model = make()
        #expect(!model.usesCalendar && calendar.state.withLock { $0.asked } == 0)
        calendar.state.withLock { $0.allows = false }
        await model.useCalendar(true)
        #expect(!model.usesCalendar && model.isCalendarDenied)
        await model.useCalendar(true)
        #expect(calendar.state.withLock { $0.asked } == 1)
        // Allowed in System Settings later.
        calendar.state.withLock { $0.permission = .given }
        model.lookAtCalendar()
        #expect(model.usesCalendar && !model.isCalendarDenied)
        model = make()
        #expect(model.usesCalendar)
        await model.useCalendar(false)
        #expect(!model.usesCalendar && !model.isCalendarDenied && !make().usesCalendar)
    }

    @Test func guestsAreInNothingButTheSearchForNames() async throws {
        let model = make(), session = model.session
        await model.useCalendar(true)
        session.beginCall()
        let id = try #require(session.callID)
        #expect(await eventually { session.guests == ["Gila Quillfeather"] && session.notes != nil })
        for text in ["What does the beta cost?", "It is three hundred and forty dollars for each user."] { session.apply(TranscriptUpdate(text: text, isFinal: true, began: Date(), language: .english), from: .them) }
        #expect(await eventually { model.liveCall?.answers.last?.state == .done })
        await model.stop()
        let call = try #require(model.library.call(id))
        let saved = String(decoding: try JSONEncoder().encode(call), as: UTF8.self)
        #expect(call.participants.isEmpty && !saved.contains("Gila") && !saved.contains("Quillfeather"))
        #expect(ai.asked.withLock { asked in !asked.isEmpty && !asked.contains { $0.contains("Quillfeather") } })
        #expect(model.pastCalls(matching: "Quillfeather").isEmpty)
    }

    @Test func aPrivateCallAndATestRunDoNotLook() async throws {
        let model = make()
        await model.useCalendar(true)
        model.session.startsPrivate = true
        model.session.beginCall()
        await model.stop()
        model.session.startsPrivate = false
        model.isUnattended = true
        model.session.beginCall()
        await model.stop()
        model.isUnattended = false
        #expect(calendar.state.withLock { $0.read } == 0)
        // One that becomes private lets go of them.
        model.session.beginCall()
        #expect(await eventually { !model.session.guests.isEmpty })
        model.session.makePrivate()
        #expect(model.session.guests.isEmpty)
        await model.stop()
    }

    @Test func aGuestIsNamedOnlyWhenSaidJustSo() async throws {
        func named(_ words: String, as name: String, said: String) async -> [String] {
            let spoken = SpokenNames(), key = SpokenNames.Key(side: .them, voice: 1)
            let lines = [SpokenNames.Labeled(key: key, isInRoom: false, time: .now, text: words, side: .them)]
            let reply = #"{"speakers":[{"label":"Voice 1","name":"\#(name)","evidence":[{"kind":"introduced","line":0,"said":"\#(said)"}]}]}"#
            await spoken.finish(lines, unnamed: [key], participants: [], guests: ["Dana Levi", "Tom"], userName: "Noa", language: .english, using: ai.assistant(reply))
            return Array(spoken.names.values)
        }
        #expect(await named("Hi, I'm Dana", as: "Dana Levi", said: "Dana") == ["Dana Levi"])
        #expect(await named("היי, אני דנה", as: "Dana Levi", said: "דנה") == ["Dana Levi"])
        #expect(await named("Hi, I'm Dina", as: "Dana Levi", said: "Dina") == [])
        #expect(await named("Hi, I'm Dina", as: "Dina", said: "Dina") == ["Dina"])
        #expect(ai.asked.withLock { $0.last?.contains("Dana Levi\nTom") } == true)
    }
}
