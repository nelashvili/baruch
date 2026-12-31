@testable import Baruch
@testable import BaruchKit
import Foundation
import Synchronization
import Testing

/// Settings that stay in memory. Real ones leave a file in ~/Library/Preferences for each test.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}

@MainActor
struct UsageLogTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-usage-\(UUID().uuidString)")
    private let defaults: UserDefaults = MemoryDefaults()
    private let event = UsageEvent(name: .callEnded, values: [.answersAsked: .rough(3), .isKept: .flag(true), .ended: .name(CallTally.Ending.user)])

    /// As for a user who said yes, unless a test says otherwise.
    init() { defaults.set(true, forKey: UsageLog.onKey) }

    private final class Server: Sendable {
        let bodies = Mutex<[Data]>([])
        let status = Mutex<Int?>(200)
    }

    private func make(_ server: Server = Server(), isActive: Bool = true) -> UsageLog {
        UsageLog(isActive: isActive, defaults: defaults, file: folder.appending(path: "usage.json")) { body in
            server.bodies.withLock { $0.append(body) }
            return server.status.withLock { $0 }
        }
    }

    private func batch(_ server: Server, _ index: Int = 0) throws -> [[String: Any]] {
        let body = server.bodies.withLock { $0[index] }
        return try #require((JSONSerialization.jsonObject(with: body) as? [String: Any])?["batch"] as? [[String: Any]])
    }

    @Test func isSentOnceADayAndTheFirstTimeAfterAnHour() async throws {
        let server = Server(), log = make(server), start = Date()
        log.add(event)
        await log.sendIfDue(now: start + 60)
        #expect(server.bodies.withLock { $0.isEmpty })
        await log.sendIfDue(now: start + 3_700)
        #expect(server.bodies.withLock { $0.count } == 1 && log.waiting.isEmpty)
        log.add(event)
        log.add(event)
        await log.sendIfDue(now: start + 3_700 + 80_000)
        #expect(server.bodies.withLock { $0.count } == 1)
        await log.sendIfDue(now: start + 3_700 + 86_400)
        #expect(try batch(server, 1).count == 2)
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func whatIsSentHasNoProfileAndNoPlace() async throws {
        let server = Server(), log = make(server)
        log.add(event)
        await log.sendIfDue(always: true)
        let sent = try #require(batch(server).first), properties = try #require(sent["properties"] as? [String: Any])
        #expect(sent["event"] as? String == "call_ended" && sent["distinct_id"] as? String == defaults.string(forKey: UsageLog.idKey))
        #expect(properties["answers_asked"] as? String == "1_to_5" && properties["kept"] as? Bool == true && properties["ended"] as? String == "user")
        #expect(properties["$process_person_profile"] as? Bool == false && properties["$geoip_disable"] as? Bool == true)
        #expect(Set(properties.keys) == ["answers_asked", "kept", "ended", "app_version", "platform", "macos", "chip", "$process_person_profile", "$geoip_disable"])
    }

    @Test func waitsOnDiskWhenItCouldNotBeSent() async throws {
        let server = Server(), log = make(server), later = Date() + 7_200
        server.status.withLock { $0 = nil }
        log.add(event)
        await log.sendIfDue(now: later)
        await log.sendIfDue(now: later + 60)  // Not again so soon.
        #expect(server.bodies.withLock { $0.count } == 1)
        let next = make(server)
        #expect(next.waiting.count == 1)
        server.status.withLock { $0 = 200 }
        await next.sendIfDue(now: later)
        #expect(next.waiting.isEmpty && make(server).waiting.isEmpty)
    }

    @Test func aRefusedBatchDoesNotHoldUpTheNext() async {
        let server = Server(), log = make(server)
        server.status.withLock { $0 = 400 }
        log.add(event)
        await log.sendIfDue(always: true)
        #expect(log.waiting.isEmpty)
    }

    @Test func turningItOffDeletesWhatWaitsAndTheID() async throws {
        let server = Server(), log = make(server)
        log.add(event)
        let id = try #require(defaults.string(forKey: UsageLog.idKey))
        log.isOn = false
        log.add(event)
        await log.sendIfDue(always: true)
        #expect(server.bodies.withLock { $0.isEmpty } && log.waiting.isEmpty && defaults.string(forKey: UsageLog.idKey) == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "usage.json").path))
        #expect(!make(server).isOn)
        log.isOn = true
        #expect(defaults.string(forKey: UsageLog.idKey) != id && defaults.string(forKey: UsageLog.idKey) != nil)
    }

    private var hasFile: Bool { FileManager.default.fileExists(atPath: folder.appending(path: "usage.json").path) }
    private var kept: [Any?] { [UsageLog.onKey, UsageLog.idKey, UsageLog.sentKey, UsageLog.runningKey, UsageLog.versionKey].map { defaults.object(forKey: $0) } }

    @Test(arguments: [true, false]) func beforeAnAnswerNothingIsKeptOrSent(_ answer: Bool) async throws {
        let before = Usage.report; defer { Usage.report = before }
        defaults.removeObject(forKey: UsageLog.onKey)
        let server = Server()
        for _ in 0..<2 {  // Closed without an answer, it is asked again.
            let log = make(server)
            #expect(log.isUnanswered && !log.isOn)
            log.begin()
            log.add(event)
            await log.sendIfDue(always: true)
            #expect(log.waiting.isEmpty && !hasFile && kept.allSatisfy { $0 == nil } && log.isUnanswered)
            log.end()
        }
        let log = make(server)
        log.isOn = answer
        log.add(event)
        await log.sendIfDue(always: true)
        #expect(!log.isUnanswered && !make(server).isUnanswered && make(server).isOn == answer)
        #expect(server.bodies.withLock { $0.count } == (answer ? 1 : 0) && (defaults.string(forKey: UsageLog.idKey) != nil) == answer)
        #expect(!hasFile)
    }

    @Test(arguments: [true, false]) func whatAnEarlierVersionLeftWaitsForTheAnswer(_ answer: Bool) async throws {
        let server = Server()
        make(server).add(event)
        let id = try #require(defaults.string(forKey: UsageLog.idKey))
        defaults.removeObject(forKey: UsageLog.onKey)  // It only remembered the switch when it was used.
        let log = make(server)
        log.add(event)
        await log.sendIfDue(always: true)
        #expect(log.isUnanswered && server.bodies.withLock { $0.isEmpty } && hasFile)
        log.isOn = answer
        await log.sendIfDue(always: true)
        #expect(!hasFile)
        guard answer else { return #expect(server.bodies.withLock { $0.isEmpty } && defaults.string(forKey: UsageLog.idKey) == nil) }
        let sent = try batch(server)
        #expect(sent.count == 1 && sent.first?["distinct_id"] as? String == id)
    }

    @Test(arguments: [true, false]) func whoeverUsedTheSwitchIsNotAsked(_ isOn: Bool) {
        defaults.set(isOn, forKey: UsageLog.onKey)
        let log = make()
        #expect(!log.isUnanswered && log.isOn == isOn)
    }

    @Test func keepsOnlyTheNewest() {
        let log = make()
        for _ in 0..<(UsageLog.most + 5) { log.add(event) }
        #expect(log.waiting.count == UsageLog.most)
    }

    @Test func aBuildThatIsNotPublishedKeepsNothing() async {
        defaults.removeObject(forKey: UsageLog.onKey)
        let server = Server(), log = make(server, isActive: false)
        #expect(!log.isUnanswered)
        log.add(event)
        await log.sendIfDue(always: true)
        #expect(log.waiting.isEmpty && server.bodies.withLock { $0.isEmpty } && defaults.string(forKey: UsageLog.idKey) == nil)
    }

    @Test func onlyCommonMacsAreTold() {
        #expect(UsageLog.known(chip: "Apple M4 Pro") == "Apple M4" && UsageLog.known(chip: "Apple M5") == "Apple M5" && UsageLog.known(chip: "Dana's chip") == "other")
    }

    @Test func onlyTheDateIsKept() throws {
        let time = try Date("2026-12-27T23:41:07Z", strategy: .iso8601)
        #expect(UsageLog.entry(event, about: [:], at: time)["timestamp"] as? String == "2026-12-27T00:00:00Z")
    }
}
