import BaruchBlood
import CBaruchCore
import Foundation
import Synchronization
import Testing
@testable import BaruchCore

/// Work on a clip from its first short pause, and what goes on when the core fails.
struct EarlyStartTests {
    private static let rate = ClipCutter.rate
    private static func voice(_ seconds: Double) -> [Float] {
        (0..<Int(seconds * Double(rate))).map { (Float($0 % 40) / 20 - 1) * 0.3 * ($0 % 4000 < 3200 ? 1 : 0.1) }
    }
    private static func quiet(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * Double(rate))) }

    private final class Work: EarlyWork {
        let clip: SpeechClip
        private let cancelled = Mutex(false)
        init(_ clip: SpeechClip) { self.clip = clip }
        func cancel() { cancelled.withLock { $0 = true } }
        var isCancelled: Bool { cancelled.withLock { $0 } }
    }

    /// Keeps what a feed begins.
    private final class Begun: Sendable {
        private let all = Mutex<[Work]>([])
        var works: [Work] { all.withLock { $0 } }
        func start(usesWhisper: Bool = false) -> EarlyStart {
            EarlyStart(usesWhisper: { usesWhisper }) { clip in
                let work = Work(clip)
                self.all.withLock { $0.append(work) }
                return work
            }
        }
    }

    private func play(_ sound: [Float], into feed: ClipFeed) throws {
        for i in stride(from: 0, to: sound.count, by: 320) { try feed.add(.mono16k(Array(sound[i..<min(i + 320, sound.count)]))) }
    }

    private func clips(of feed: ClipFeed) async -> [SpeechClip] {
        var all: [SpeechClip] = []
        for await clip in feed.clips { all.append(clip) }
        return all
    }

    @Test func aClipComesWithWhatWasBegunInItsPause() async throws {
        guard usesBlood else { return }
        let begun = Begun(), feed = ClipFeed(sides: BothSides(), early: begun.start())
        // The gap of 0.4 s is no end, so what was begun in it is given up.
        try play(Self.voice(1) + Self.quiet(0.4) + Self.voice(1) + Self.quiet(1.5), into: feed)
        feed.finish()
        let clips = await clips(of: feed)
        #expect(clips.count == 1 && begun.works.count == 2)
        #expect(begun.works.map(\.isCancelled) == [true, false])
        let clip = try #require(clips.first)
        #expect(clip.early as? Work === begun.works.last)
        #expect(begun.works.last?.clip.samples == clip.samples, "In silence it hears the very same")
    }

    @Test func nothingIsBegunWhileAClipWaits() async throws {
        let begun = Begun(), sides = BothSides()
        let mine = ClipFeed(sides: sides, early: begun.start()), theirs = ClipFeed(sides: sides, early: nil)
        try play(Self.voice(1) + Self.quiet(1), into: theirs)
        try play(Self.voice(1) + Self.quiet(1), into: mine)
        #expect(begun.works.isEmpty)
        theirs.finish()
        for await clip in theirs.clips { theirs.done(clip, since: .now) }
        mine.finish()
        for await clip in mine.clips {
            #expect(clip.early == nil)
            mine.done(clip, since: .now)
        }
    }

    @Test(arguments: [true, false]) func whisperIsLeftAloneWhileTheOtherSideSpeaks(usesWhisper: Bool) throws {
        guard usesBlood else { return }
        let begun = Begun(), sides = BothSides()
        let mine = ClipFeed(sides: sides, early: begun.start(usesWhisper: usesWhisper)), theirs = ClipFeed(sides: sides, early: nil)
        try play(Self.voice(1), into: theirs)
        try play(Self.voice(1) + Self.quiet(0.5), into: mine)
        #expect(begun.works.count == (usesWhisper ? 0 : 1))
        mine.finish()
        theirs.finish()
    }

    /// Or after the first long silence nothing would ever be begun early again.
    @Test func aLongSilenceIsNoClipThatWaits() async throws {
        let feed = ClipFeed()
        try play(Self.voice(1) + Self.quiet(10), into: feed)
        feed.finish()
        var lulls = 0
        for await clip in feed.clips {
            lulls += clip.isLull ? 1 : 0
            feed.done(clip, since: .now)
        }
        #expect(lulls == 1 && feed.backlog == Backlog())
    }

    // MARK: The cutter

    private static func cuts(_ events: [BloodClips.Event]) -> [ClipCutter.Clip] {
        events.compactMap { if case .clip(let start, let samples, _) = $0 { .init(samples: samples, start: start) } else { nil } }
    }

    @Test func theCutsAreThoseOfSwift() {
        var dice = SystemRandomNumberGenerator()
        for _ in 0..<20 {
            let sound = MadeUpSound.random(&dice, parts: 12), samples = sound.samples
            var ours = CallClips(), swift = CallClips(nil), a: [BloodClips.Event] = [], b: [BloodClips.Event] = []
            sound.eachChunk(of: samples) {
                a += ours.add($0)
                b += swift.add($0)
                #expect(ours.hasSpeech == swift.hasSpeech && ours.recentStart == swift.recentStart && ours.recent.count <= 16 * Self.rate + $0.count)
            }
            (a, b) = (a + ours.finish(), b + swift.finish())
            #expect(ours.isOnBlood == usesBlood)
            #expect(Self.cuts(a).map(\.start) == Self.cuts(b).map(\.start) && Self.cuts(a).map(\.samples) == Self.cuts(b).map(\.samples))
        }
    }

    @Test(arguments: [0.5, 1.2, 2.3, 3.1, 4.0]) func afterATrapSwiftGoesOnWithoutLosingSound(at seconds: Double) throws {
        let sound = Self.voice(1) + Self.quiet(1) + Self.voice(2) + Self.quiet(1) + Self.voice(1)
        var clips = CallClips(try Trapping(after: Int(seconds * 50))), events: [BloodClips.Event] = []
        for i in stride(from: 0, to: sound.count, by: 320) { events += clips.add(Array(sound[i..<i + 320])) }
        events += clips.finish()
        #expect(!clips.isOnBlood && events.contains(.wentOn))
        let cuts = Self.cuts(events)
        for part in [0.0...1, 2...4, 5...6] {
            #expect(cuts.contains { Double($0.start) / 16_000 <= part.lowerBound + 0.05 && Double($0.start + $0.samples.count) / 16_000 >= part.upperBound - 0.05 }, "\(part)")
        }
        #expect(zip(cuts, cuts.dropFirst()).allSatisfy { $0.start + $0.samples.count <= $1.start })
        #expect(cuts.allSatisfy { $0.samples == Array(sound[$0.start..<$0.start + $0.samples.count]) })
    }

    private final class Trapping: BloodClips {
        private var left: Int
        init(after count: Int) throws { left = count; try super.init() }
        override func add(_ sound: [Float]) throws -> [Event] {
            left -= 1
            // A real one: the core refuses a text that is nowhere but isn't empty.
            if left < 0 { _ = try checked { baruch_questions_find(0, nil, 5, false, nil, 0, nil, 0) } }
            return try super.add(sound)
        }
    }

    // MARK: Whisper

    /// It goes on working for a request until the connection closes, and the next clip waits behind it.
    @Test func givingUpClosesTheConnectionToWhisper() async throws {
        let folder = URL.temporaryDirectory.appending(path: "early test \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Never answers a clip, and says when the clip came and when its connection closed.
        try Data("""
            #!/usr/bin/python3
            import socket, sys, threading
            server = socket.create_server(("127.0.0.1", int(sys.argv[sys.argv.index("--port") + 1])))
            def serve(connection):
                data = connection.recv(65536)
                if data.startswith(b"GET"):
                    connection.sendall(b"HTTP/1.1 200 OK\\r\\nContent-Length: 0\\r\\nConnection: close\\r\\n\\r\\n")
                    return connection.close()
                open(sys.argv[2] + "/came", "w")
                try:
                    while connection.recv(65536): pass
                except OSError: pass
                open(sys.argv[2] + "/closed", "w")
            while True: threading.Thread(target=serve, args=(server.accept()[0],), daemon=True).start()
            """.utf8).write(to: folder.appending(path: "server"))
        let program = folder.appending(path: "server").path
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program)
        func isThere(_ name: String) async -> Bool {
            for _ in 0..<200 {
                if FileManager.default.fileExists(atPath: folder.appending(path: name).path) { return true }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return false
        }

        let server = try await WhisperServer.start(binary: program, language: "he", model: folder)
        defer { server.stop() }
        let work = Task { try await server.transcribe(Self.voice(1), speech: 1) }
        #expect(await isThere("came"))
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "closed").path))
        work.cancel()
        #expect(await isThere("closed"))
        await #expect(throws: (any Error).self) { try await work.value }
    }
}
