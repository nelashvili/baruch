@testable import Baruch
@testable import BaruchKit
import Foundation
import Synchronization
import Testing

/// What goes wrong while usage waits or is sent.
@MainActor @Suite(.serialized)
struct UsageEdgeTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-usage-\(UUID().uuidString)")
    private let defaults: UserDefaults = MemoryDefaults()
    private var file: URL { folder.appending(path: "usage.json") }
    init() { defaults.set(true, forKey: UsageLog.onKey) }
    private let event = UsageEvent(name: .callEnded, values: [.answersAsked: .rough(3)])
    private let started = UsageEvent(name: .callStarted, values: [.files: .rough(1)])
    private final class Server: Sendable {
        let bodies = Mutex<[Data]>([]); let status = Mutex<Int?>(200); let held = Mutex(false)
        var count: Int { bodies.withLock { $0.count } }
        func uuids(_ i: Int) -> [String] { bodies.withLock { ((try? JSONSerialization.jsonObject(with: $0[i]) as? [String: Any])?["batch"] as? [[String: Any]] ?? []).compactMap { $0["uuid"] as? String } } }
        func ids(_ i: Int) -> Set<String> { bodies.withLock { Set(((try? JSONSerialization.jsonObject(with: $0[i]) as? [String: Any])?["batch"] as? [[String: Any]] ?? []).compactMap { $0["distinct_id"] as? String }) } }
    }
    private func make(_ s: Server) -> UsageLog {
        UsageLog(isActive: true, defaults: defaults, file: file) { body in
            s.bodies.withLock { $0.append(body) }
            while s.held.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) }
            return s.status.withLock { $0 }
        }
    }
    private func until(_ c: () -> Bool) async { for _ in 0..<400 where !c() { try? await Task.sleep(for: .milliseconds(5)) } }

    @Test(arguments: [200, 204, 400, 401, 413, 302, 408, 429, 500, 503, nil] as [Int?])
    func statuses(_ status: Int?) async {
        let s = Server(), log = make(s); s.status.withLock { $0 = status }
        log.add(event)
        let t = Date() + 3_700
        await log.sendIfDue(now: t)
        let gone = log.waiting.isEmpty
        await log.sendIfDue(now: t + 3_599)
        let soon = s.count
        s.status.withLock { $0 = 200 }
        await log.sendIfDue(now: t + 3_601)
        let retried = status == nil || status == 408 || status == 429 || status! >= 500 || status == 302
        #expect(gone == !retried && soon == 1 && s.count == (retried ? 2 : 1))
    }

    @Test func offAndOnWhileSending() async {
        let s = Server(), log = make(s); s.held.withLock { $0 = true }
        log.add(event)
        let old = defaults.string(forKey: UsageLog.idKey)
        let sending = Task { await log.sendIfDue(always: true) }
        await until { s.count == 1 }
        log.isOn = false
        #expect(!FileManager.default.fileExists(atPath: file.path))
        log.isOn = true
        log.add(started)
        s.held.withLock { $0 = false }
        await sending.value
        #expect(log.waiting.count == 1)
        #expect(defaults.string(forKey: UsageLog.idKey) != old)
        await log.sendIfDue(now: Date() + 3_700)
        #expect(s.count == 2, "the first batch of the new ID goes an hour after switching on")
        if s.count == 2 { #expect(s.ids(1).isDisjoint(with: s.ids(0))) }
    }

    @Test func offWhileSendingLeavesNothing() async {
        let s = Server(), log = make(s); s.held.withLock { $0 = true }
        log.add(event)
        let sending = Task { await log.sendIfDue(always: true) }
        await until { s.count == 1 }
        log.isOn = false
        s.held.withLock { $0 = false }
        await sending.value
        #expect(!FileManager.default.fileExists(atPath: file.path) && log.waiting.isEmpty)
        for k in [UsageLog.idKey, UsageLog.sentKey, UsageLog.runningKey, UsageLog.versionKey] { #expect(defaults.object(forKey: k) == nil) }
    }

    @Test func eventsDuringASendStay() async {
        let s = Server(), log = make(s); s.held.withLock { $0 = true }
        for _ in 0..<500 { log.add(event) }
        let sending = Task { await log.sendIfDue(always: true) }
        await until { s.count == 1 }
        for _ in 0..<7 { log.add(started) }
        #expect(log.waiting.count == 500)
        s.held.withLock { $0 = false }
        await sending.value
        #expect(log.waiting.count == 7 && make(s).waiting.count == 7)
        await log.sendIfDue(now: Date() + 86_401)
        #expect(Set(s.uuids(0)).isDisjoint(with: s.uuids(1)) && s.uuids(1).count == 7)
    }

    @Test func quitMidSendResendsTheSameUUIDs() async {
        let s = Server(), log = make(s); s.held.withLock { $0 = true }
        log.add(event); log.add(event)
        let sending = Task { await log.sendIfDue(always: true) }
        await until { s.count == 1 }
        let next = make(s)  // the app was killed
        s.held.withLock { $0 = false }
        await next.sendIfDue(always: true); await sending.value
        #expect(s.count == 2 && s.uuids(0) == s.uuids(1))
    }

    @Test func clockBackAndForward() async {
        let s = Server(), log = make(s), t = Date()
        log.add(event); await log.sendIfDue(now: t + 3_700); #expect(s.count == 1)
        log.add(event); await log.sendIfDue(now: t - 86_400 * 30); #expect(s.count == 2)
        log.add(event); await log.sendIfDue(now: t + 86_400 * 365); #expect(s.count == 3)
        log.add(event); await log.sendIfDue(now: t + 100); #expect(s.count == 4)
    }

    @Test func clockWrongDuringAFailure() async {
        let s = Server(), log = make(s), t = Date(); s.status.withLock { $0 = 503 }
        log.add(event); await log.sendIfDue(now: t + 86_400 * 365)
        s.status.withLock { $0 = 200 }
        await log.sendIfDue(now: t + 86_400 * 3)  // the clock was put right, days ago
        #expect(s.count == 2)
    }

    @Test(arguments: ["", "{", "{}", "[1,2]", "[{}]", "[{\"a\":1}]", "null"])
    func damaged(_ text: String) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults.set("x", forKey: UsageLog.idKey)
        try text.write(to: file, atomically: true, encoding: .utf8)
        let s = Server(), log = make(s)
        log.add(event)
        await log.sendIfDue(always: true)
        #expect(s.count == 1)
        #expect(log.waiting.isEmpty, "\(text) left \(log.waiting.count)")
    }

    @Test func restartBeforeTheFirstHour() async {
        let s = Server(), t = Date()
        let a = make(s); a.add(event); await a.sendIfDue(now: t + 1_800)
        let id = defaults.string(forKey: UsageLog.idKey)
        let b = make(s); b.add(event); await b.sendIfDue(now: t + 3_000)
        #expect(s.count == 0)
        await b.sendIfDue(now: t + 3_700)
        #expect(s.count == 1 && s.uuids(0).count == 2 && s.ids(0) == [id!])
    }

    private func bad(_ log: UsageLog) -> [Bool] { log.waiting.filter { $0["event"] as? String == "ended_badly" }.compactMap { ($0["properties"] as? [String: Any])?["during_call"] as? Bool } }
    @Test func crashes() async {
        let before = Usage.report; defer { Usage.report = before }
        let s = Server()
        let a = make(s); a.begin()
        let b = make(s); b.begin(); #expect(bad(b) == [false])
        b.add(started)
        let c = make(s); c.begin(); #expect(bad(c) == [false, true])
        c.add(started); c.add(event)
        let d = make(s); d.begin(); #expect(bad(d) == [false, true, false]); d.end()
        let e = make(s); e.begin(); #expect(bad(e).count == 3); e.end()
    }
    @Test func crashAfterOffAndOn() async {
        let before = Usage.report; defer { Usage.report = before }
        let s = Server(), a = make(s); a.begin(); a.isOn = false; a.isOn = true
        let b = make(s); b.begin()
        #expect(bad(b) == [false])
    }
    @Test func turnedOnDuringACallItKnowsOfIt() {
        let before = Usage.report; defer { Usage.report = before }
        let s = Server(), a = make(s); a.begin(); a.isOn = false; a.add(started); a.isOn = true
        let b = make(s); b.begin()
        #expect(bad(b) == [true])
    }
    @Test func updateIsTold() {
        let before = Usage.report; defer { Usage.report = before }
        let s = Server(); defaults.set("0.1-old", forKey: UsageLog.versionKey)
        let a = make(s); a.begin()
        #expect(a.waiting.map { $0["event"] as? String } == ["update"])
        let b = make(s); b.begin(); #expect(b.waiting.filter { $0["event"] as? String == "update" }.count == 1)
    }
}
