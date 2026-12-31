import BaruchNotes
import EventKit
import Foundation

/// The guests of the meeting that is on now, from the user's calendar, as names that are likely to be said in the call.
///
/// Whoever was invited may not be there, so these are only for `SpokenNames`: they are never shown, saved or put in the title. CalendarGuests.kt
/// has the same rules for Android.
enum CalendarGuests {
    struct Event: Equatable, Sendable {
        struct Guest: Equatable, Sendable {
            var name: String
            var isUser = false
            /// Not a room, a resource or a group.
            var isPerson = true
            var hasDeclined = false
        }

        /// The same for the same meeting in two calendars.
        var id: String
        var starts, ends: Date
        var isAllDay = false
        var isCancelled = false
        /// Where it says how to join.
        var text = ""
        var guests: [Guest] = []
    }

    /// Someone can be a little early. After its end it is another call.
    static let early: TimeInterval = 5 * 60
    /// In a larger meeting several people have the same first name, and most say nothing.
    static let most = 30

    /// The names, or none unless exactly one meeting can be this call. `app` is nil for only the microphone.
    static func names(in events: [Event], at time: Date, app: String?, userName: String) -> [String] {
        let isUser = SpeakerNamer.fold(userName)
        var ids: Set<String> = []
        let fitting = events.filter { event in
            guard !event.isAllDay, !event.isCancelled, event.starts.addingTimeInterval(-early) <= time, time < event.ends,
                  // Also colleagues' calendars can be there, with meetings of theirs.
                  event.guests.contains(where: { $0.isUser && !$0.hasDeclined }), event.guests.contains(where: { !$0.isUser && $0.isPerson && !$0.hasDeclined }),
                  fits(event.text, app) else { return false }
            return ids.insert(event.id).inserted
        }
        let linked = fitting.filter { app != nil && !Service.found(in: $0.text).isEmpty }
        guard let event = fitting.count == 1 ? fitting[0] : linked.count == 1 ? linked[0] : nil else { return [] }
        var names: [String] = []
        for guest in event.guests where !guest.isUser && guest.isPerson && !guest.hasDeclined {
            guard let name = readable(guest.name), SpeakerNamer.fold(name) != isUser, !names.contains(name) else { continue }
            names.append(name)
        }
        return names.count <= most ? names : []
    }

    /// Without what comes after it in a company's address book, and "Levi, Dana" the right way round. Nil for an address.
    static func readable(_ name: String) -> String? {
        var name = name.replacing(#/\s*[(\[|].*$/#, with: "")
        let parts = name.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2 { name = parts[1] + " " + parts[0] }
        name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard name.count >= 2, name.count <= 60, name.contains(where: \.isLetter), !name.contains("@") else { return nil }
        return name
    }

    // MARK: Which app

    enum Service: CaseIterable {
        case zoom, meet, teams, webex

        private var links: [String] {
            switch self {
            case .zoom: ["zoom.us/", "zoomgov.com/"]
            case .meet: ["meet.google.com/"]
            case .teams: ["teams.microsoft.com/", "teams.live.com/"]
            case .webex: ["webex.com/"]
            }
        }

        static func found(in text: String) -> Set<Service> {
            let text = text.lowercased()
            return Set(allCases.filter { $0.links.contains { text.contains($0) } })
        }

        static func of(app: String) -> Service? {
            app.hasPrefix("us.zoom.") ? .zoom : app.hasPrefix("com.microsoft.teams") ? .teams : app.hasPrefix("com.cisco.webex") || app.hasPrefix("Cisco-Systems.Spark") ? .webex : nil
        }
    }

    /// A meeting with a link to another app isn't this call. A browser can have any of them.
    private static func fits(_ text: String, _ app: String?) -> Bool {
        guard let app, !MeetingAppFinder.isBrowser(app) else { return true }
        let found = Service.found(in: text)
        return found.isEmpty || Service.of(app: app).map(found.contains) == true
    }
}

/// The way to the calendar. It only reads.
struct CalendarAccess: Sendable {
    enum Permission { case notAsked, given, denied }

    var permission: @Sendable () -> Permission
    /// Has macOS ask the user, the first time.
    var ask: @Sendable () async -> Bool
    /// What is on at that time or begins soon after.
    var events: @Sendable (Date) async -> [CalendarGuests.Event]

    static let mac = CalendarAccess(permission: {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .given
        case .notDetermined: .notAsked
        default: .denied
        }
    }, ask: { (try? await EKEventStore().requestFullAccessToEvents()) ?? false }, events: { await read(at: $0) })

    /// Takes a moment with many calendars, so it stays off the main thread.
    @concurrent private static func read(at time: Date) async -> [CalendarGuests.Event] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let store = EKEventStore()
        return store.events(matching: store.predicateForEvents(withStart: time, end: time.addingTimeInterval(CalendarGuests.early), calendars: nil)).map(CalendarGuests.Event.init)
    }
}

private extension CalendarGuests.Event {
    init(_ event: EKEvent) {
        var people = event.attendees ?? []
        // Some calendars don't have the organizer among the guests.
        if let organizer = event.organizer, !people.contains(where: { $0.url == organizer.url }) { people.append(organizer) }
        self.init(id: event.calendarItemExternalIdentifier ?? event.calendarItemIdentifier, starts: event.startDate, ends: event.endDate, isAllDay: event.isAllDay,
                  isCancelled: event.status == .canceled, text: [event.location, event.url?.absoluteString, event.notes].compactMap { $0 }.joined(separator: "\n"),
                  guests: people.map { person in
                      Guest(name: person.name ?? "", isUser: person.isCurrentUser, isPerson: [.person, .unknown].contains(person.participantType) && !person.url.absoluteString.contains("calendar.google.com"),
                            hasDeclined: person.participantStatus == .declined)
                  })
    }
}
