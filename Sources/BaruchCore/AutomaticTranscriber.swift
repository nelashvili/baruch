import AVFoundation
import Foundation
import Synchronization

/// Works out the language of each clip, so nothing has to be shown in the wrong language first. Both of Apple's engines
/// hear every clip; the one that understood it gives the text, or Whisper does for Hebrew if it's installed.
/// Unless the call is in Hebrew, a live English engine also shows words as they are spoken. In Hebrew there is a draft instead,
/// which goes its own way (`HebrewDrafts`).
final class AutomaticTranscriber: Transcriber {
    private struct Attempt: Sendable {
        let clip: SpeechClip
        let speech: Double
        var engineFailed = false
        var english = Heard(pieces: [], isFinal: true)
        var hebrew = Heard(pieces: [], isFinal: true)
        var guess: CallLanguage {
            CallLanguageDetector.guess(english: .init(english), hebrew: .init(hebrew))
        }
    }

    /// Unclear openings are held back this long, in seconds of audio, before taking the better guess.
    private static let patience = 10.0

    /// What the engines have begun on a clip that may be about to end.
    private final class Early: EarlyWork {
        let speech: Task<Double?, Never>
        let english, hebrew: Task<Heard, any Error>?
        let whisper: Task<String, any Error>?

        init(on clip: SpeechClip, begins: EarlyStart.Switches, whisper: LazyWhisper?) {
            let speech = Task(priority: .userInitiated) { SpeechCheck.speech(in: clip) }
            func recognize(as language: CallLanguage) -> Task<Heard, any Error>? {
                guard begins.apple else { return nil }
                return Task(priority: .userInitiated) {
                    guard await speech.value != nil else { return Heard(pieces: [], isFinal: true) }
                    try Task.checkCancellation()
                    return try await AutomaticTranscriber.recognize(clip.samples, as: language)
                }
            }
            self.speech = speech
            (english, hebrew) = (recognize(as: .english), recognize(as: .hebrew))
            self.whisper = whisper.map { whisper in
                Task(priority: .userInitiated) {
                    guard let speech = await speech.value else { return "" }
                    try Task.checkCancellation()
                    return try await whisper.server().transcribe(clip.samples, speech: speech)
                }
            }
        }

        func cancel() {
            english?.cancel()
            hebrew?.cancel()
            whisper?.cancel()
        }
    }

    private let feed: ClipFeed
    private let preview: LivePreview
    private let drafts: HebrewDrafts
    private let worker: Task<Void, any Error>

    static func start(
        whisper: LazyWhisper?, detected: DetectedLanguage, expected: CallLanguage?, sides: BothSides, begins: EarlyStart.Switches,
        onDraft: @escaping @Sendable (DraftChange) -> Void, onUpdate: @escaping @Sendable (TranscriptUpdate) -> Void
    ) async throws -> AutomaticTranscriber {
        // Downloads Apple's models now if they're missing, rather than in the middle of the call.
        for language in CallLanguage.automatic { _ = try await recognize([], as: language) }
        let new = AutomaticTranscriber(whisper: whisper, detected: detected, expected: expected, sides: sides, begins: begins, onDraft: onDraft, onUpdate: onUpdate)
        await new.preview.begin()
        return new
    }

    private init(
        whisper: LazyWhisper?, detected: DetectedLanguage, expected: CallLanguage?, sides: BothSides, begins: EarlyStart.Switches,
        onDraft: @escaping @Sendable (DraftChange) -> Void, onUpdate: @escaping @Sendable (TranscriptUpdate) -> Void
    ) {
        preview = LivePreview(onUpdate: onUpdate)
        drafts = HebrewDrafts(onDraft: onDraft)
        /// Whether Whisper will write this side's next clip, as far as is known.
        let isHebrew = Mutex(false)
        let takesWhisper: @Sendable () -> Bool = { whisper != nil && isHebrew.withLock { $0 } }
        feed = ClipFeed(sides: sides, early: EarlyStart(usesWhisper: {
            let usesWhisper = begins.whisper && takesWhisper()
            return begins.apple || usesWhisper ? usesWhisper : nil
        }, begin: { Early(on: $0, begins: begins, whisper: begins.whisper && takesWhisper() ? whisper : nil) }), drafts: drafts)
        worker = Task { [feed, preview, drafts] in
            SpeechCheck.warmUp()
            var detector = CallLanguageDetector()
            var undecided: [Attempt] = []
            var gaps = RecognitionGaps()

            func settle(_ attempt: Attempt, as guess: CallLanguage, whisperText: Task<String, any Error>? = nil) async {
                let language = CallLanguageDetector.checked(
                    guess, english: .init(attempt.english), hebrew: .init(attempt.hebrew),
                    expectsEnglish: expected == .english && detector.current != .hebrew && detected.value != .hebrew)
                var engineFailed = attempt.engineFailed
                var text = language == .english ? attempt.english.text : attempt.hebrew.text
                if language == .hebrew, let whisper {
                    do {
                        text = if let whisperText, language == guess { try await whisperText.value } else {
                            try await whisper.server().transcribe(attempt.clip.samples, speech: attempt.speech)
                        }
                    } catch is CancellationError {} catch {
                        engineFailed = true  // Apple's text is better than none.
                        gaps.whisperFailed = true
                        gaps.whisperReason = (error as? TranscriberError)?.reason ?? gaps.whisperReason
                    }
                }
                gaps.record(engineFailed: engineFailed, text: text)
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                drafts.settle(through: attempt.clip.endSample, hasLine: !text.isEmpty)
                preview.settle(through: attempt.clip.end, with: .init(
                    text: text, isFinal: true,
                    began: attempt.clip.began, ended: attempt.clip.ended, language: language))
            }

            func settleUndecided(as language: CallLanguage?) async {
                for held in undecided { await settle(held, as: language ?? held.guess) }
                undecided = []
            }

            for await clip in feed.clips {
                let start = ContinuousClock.now
                defer { feed.done(clip, since: start) }
                if clip.isLull { await settleUndecided(as: detected.value); continue }
                // What was begun in time stands. Only what failed there, or wasn't begun, is done now.
                let early = clip.early as? Early
                let speech = if let early { await early.speech.value } else { SpeechCheck.speech(in: clip) }
                guard let speech else {
                    drafts.settle(through: clip.endSample, hasLine: false)
                    preview.settle(through: clip.end, with: nil)
                    continue
                }
                // In a Hebrew call, Whisper starts right away instead of waiting for the language check.
                let whisperText = detector.current == .hebrew ? whisper.map { whisper in
                    Task {
                        if let text = try? await early?.whisper?.value { return text }
                        try Task.checkCancellation()
                        return try await whisper.server().transcribe(clip.samples, speech: speech)
                    }
                } : nil
                async let english = Self.heard(in: clip, as: .english, early: early?.english)
                async let hebrew = Self.heard(in: clip, as: .hebrew, early: early?.hebrew)
                // Without an answer from Apple, the clip counts as the language spoken so far.
                var attempt = Attempt(clip: clip, speech: speech)
                do { attempt.english = try await english } catch { attempt.engineFailed = true }
                do { attempt.hebrew = try await hebrew } catch { attempt.engineFailed = true }

                let before = detector.current
                let language = detector.decide(
                    english: .init(attempt.english), hebrew: .init(attempt.hebrew), hint: detected.value)
                // Also when it is the same as before: the other side may have spoken another one since.
                if let now = detector.current, !attempt.english.text.isEmpty || !attempt.hebrew.text.isEmpty { detected.report(now) }
                if let now = detector.current, now != before {
                    if now == .english { await preview.begin() } else { preview.stop() }
                    drafts.speaks(hebrew: now == .hebrew)
                }
                isHebrew.withLock { [current = detector.current] in $0 = current == .hebrew }
                if language != .hebrew {
                    whisperText?.cancel()
                    early?.cancel()
                }
                guard let language else {
                    undecided.append(attempt)
                    if clip.end - undecided[0].clip.start > Self.patience { await settleUndecided(as: nil) }
                    continue
                }
                await settleUndecided(as: language)
                await settle(attempt, as: language, whisperText: whisperText)
            }
            await settleUndecided(as: detected.value)
            preview.stop()
            drafts.end()
            if let error = gaps.error { throw error }
        }
    }

    func feed(_ buffer: AVAudioPCMBuffer) throws {
        try feed.add(buffer)
        try preview.feed(buffer)
    }

    var backlog: Backlog { feed.backlog }

    func finish() async throws {
        feed.finish()
        try await worker.value
    }

    private static func heard(in clip: SpeechClip, as language: CallLanguage, early: Task<Heard, any Error>?) async throws -> Heard {
        if let heard = try? await early?.value { return heard }
        return try await recognize(clip.samples, as: language)
    }

    static func recognize(_ samples: [Float], as language: CallLanguage) async throws -> Heard {
        let heard = Collector()
        let engine = try await AppleTranscriber.start(language: language, mode: .details) { heard.add($0) }
        // The engine never finishes if it gets no audio at all, and can miss a word that ends with the clip.
        try await withTaskCancellationHandler {
            try engine.feed(.mono16k(samples + [Float](repeating: 0, count: ClipCutter.rate / 2)))
            try await engine.finish()
        } onCancel: { engine.cancel() }
        try Task.checkCancellation()
        return heard.all
    }
}

private final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private var heard = Heard(pieces: [], isFinal: true)
    func add(_ new: Heard) { lock.withLock { if new.isFinal { heard.pieces += new.pieces } } }
    var all: Heard { lock.withLock { heard } }
}

extension AVAudioPCMBuffer {
    static func mono16k(_ samples: [Float]) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(ClipCutter.rate), channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(samples.count, 1)))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { if let from = $0.baseAddress { buffer.floatChannelData![0].update(from: from, count: samples.count) } }
        return buffer
    }
}

/// A failed language probe is harmless when another engine supplied the words.
struct RecognitionGaps {
    private var lostWords = false
    /// Apple's Hebrew filled in, with many more wrong words.
    var whisperFailed = false
    var whisperReason = TranscriberError.Reason.hebrewFellBack

    var error: TranscriberError? {
        if lostWords { return TranscriberError(.wordsLost, String(localized: "Some words may be missing because speech recognition failed for part of the call.")) }
        if whisperFailed { return TranscriberError(whisperReason, String(localized: "The Hebrew model failed for part of the call, so that part was written by Apple's and has more mistakes.")) }
        return nil
    }

    mutating func record(engineFailed: Bool, text: String) {
        guard engineFailed, !text.contains(where: { $0.isLetter || $0.isNumber }) else { return }
        lostWords = true
    }
}
