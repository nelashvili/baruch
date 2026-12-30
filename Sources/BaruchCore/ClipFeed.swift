import AVFoundation
import BaruchBlood
import Foundation

/// Audio between two pauses, at an even loudness.
public struct SpeechClip: Sendable {
    /// 16 kHz mono.
    public let samples: [Float]
    /// Seconds from the start of the audio.
    public let start: Double
    public let began: Date
    /// What was made of it before it ended.
    var early: (any EarlyWork)?
    public var ended: Date { began.addingTimeInterval(end - start) }
    /// No audio: eight seconds have passed since the last clip without another.
    public var isLull: Bool { samples.isEmpty }
    /// The sample after its last one.
    var endSample: Int { Int((end * Double(ClipCutter.rate)).rounded()) }
    public var end: Double { start + Double(samples.count) / Double(ClipCutter.rate) }
}

/// Turns recorded buffers into a stream of clips. Clips stay in memory only.
public final class ClipFeed: @unchecked Sendable {
    public let clips: AsyncStream<SpeechClip>

    private let output: AsyncStream<SpeechClip>.Continuation
    private let lock = NSLock()
    private let converter = SoundConverter(to: AVAudioFormat(standardFormatWithSampleRate: Double(ClipCutter.rate), channels: 1)!)
    private var cutter: CallClips
    private let sides: BothSides
    private let early: EarlyStart?
    private let drafts: HebrewDrafts?
    /// The work on a clip that may be about to end.
    private var attempt: (any EarlyWork)?
    private static let lull = ClipCutter.rate * 8
    private var received = 0
    private var lastClipEnd: Int?
    private var ended = false
    private var waiting = 0
    private var waitingSound = 0.0
    private var secondsPerClip = 1.0

    public convenience init() { self.init(sides: BothSides(), early: nil) }

    /// The two sides of a call share `sides`. With `early`, a clip can come with what was made of it before it ended. `drafts`
    /// hears each clip while it is built.
    init(sides: BothSides, early: EarlyStart?, drafts: HebrewDrafts? = nil, cutter: CallClips = CallClips()) {
        (clips, output) = AsyncStream.makeStream(of: SpeechClip.self)
        (self.sides, self.early, self.drafts, self.cutter) = (sides, early, drafts, cutter)
    }

    public func add(_ buffer: AVAudioPCMBuffer) throws {
        lock.lock(); defer { lock.unlock() }
        guard !ended else { return }
        let samples = Self.samples(try converter.convert(buffer))
        received += samples.count
        cutter.add(samples).forEach(handle)
        sides.speaks(self, cutter.hasSpeech)
        if cutter.hasSpeech { drafts?.hear(cutter.recent, from: cutter.recentStart) }
        if let end = lastClipEnd, received - end > Self.lull {
            if !cutter.hasSpeech { output.yield(clip([], start: end)) }  // Nothing to work on, so it isn't counted.
            lastClipEnd = nil
        }
    }

    var backlog: Backlog {
        lock.withLock { Backlog(sound: waitingSound, timeLeft: Double(waiting) * secondsPerClip) }
    }

    /// The reader calls this after each clip, with when it began working on it.
    public func done(_ clip: SpeechClip, since start: ContinuousClock.Instant) {
        guard !clip.isLull else { return }
        let took = (ContinuousClock.now - start) / .seconds(1)
        sides.waits(-1)
        lock.withLock {
            waiting -= 1
            waitingSound = waiting == 0 ? 0 : waitingSound - (clip.end - clip.start)
            secondsPerClip += (took - secondsPerClip) * 0.15
        }
    }

    public func finish() {
        lock.lock(); defer { lock.unlock() }
        guard !ended else { return }
        ended = true
        let last = Self.samples((try? converter.flush()) ?? [])
        received += last.count
        cutter.add(last).forEach(handle)
        cutter.finish().forEach(handle)
        sides.speaks(self, false)
        attempt?.cancel()
        attempt = nil
        output.finish()
    }

    private func handle(_ event: BloodClips.Event) {
        switch event {
        case .mayEnd(let start, let samples, let whole):
            attempt?.cancel()
            attempt = nil
            guard let early, let usesWhisper = early.usesWhisper(), sides.mayBegin(self, usesWhisper: usesWhisper) else { return }
            attempt = early.begin(clip(Self.padded(samples, to: whole), start: start))
        case .wentOn:
            attempt?.cancel()
            attempt = nil
        case .clip(let start, let samples, let isTried):
            if !isTried { attempt?.cancel() }
            var clip = clip(samples, start: start)
            clip.early = isTried ? attempt : nil
            attempt = nil
            drafts?.cut()
            send(clip)
        }
    }

    private func clip(_ samples: [Float], start: Int) -> SpeechClip {
        let rate = Double(ClipCutter.rate)
        return SpeechClip(samples: Self.evened(samples), start: Double(start) / rate, began: Date().addingTimeInterval(-Double(received - start) / rate))
    }

    private func send(_ clip: SpeechClip) {
        lastClipEnd = clip.endSample
        waiting += 1
        waitingSound += clip.end - clip.start
        sides.waits(1)
        output.yield(clip)
    }

    /// As long as the clip will be if it stays quiet, or the engines would hear another one.
    static func padded(_ samples: [Float], to whole: Int) -> [Float] { samples + [Float](repeating: 0, count: max(0, whole - samples.count)) }

    /// Brings quiet and loud recordings to the same level.
    static func evened(_ samples: [Float]) -> [Float] {
        let peak = samples.reduce(0) { max($0, abs($1)) }
        return peak > 0 ? samples.map { $0 * 0.9 / peak } : samples
    }

    private static func samples(_ parts: [AVAudioPCMBuffer]) -> [Float] {
        parts.flatMap { Array(UnsafeBufferPointer(start: $0.floatChannelData![0], count: Int($0.frameLength))) }
    }
}
