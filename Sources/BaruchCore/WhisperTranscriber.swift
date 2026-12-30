import AVFoundation
import Foundation

/// Transcribes clips with Whisper, in order.
final class WhisperTranscriber: Transcriber {
    private let feed: ClipFeed
    private let worker: Task<Void, any Error>

    /// The text of a clip that may be about to end. Nil if nobody seems to speak in it.
    private struct Early: EarlyWork {
        let text: Task<String?, any Error>
        func cancel() { text.cancel() }
    }

    init(
        server: WhisperServer, language: CallLanguage, sides: BothSides, begins: EarlyStart.Switches,
        onUpdate: @escaping @Sendable (TranscriptUpdate) -> Void
    ) {
        @Sendable func text(of clip: SpeechClip) async throws -> String? {
            guard let speech = SpeechCheck.speech(in: clip) else { return nil }
            try Task.checkCancellation()
            return try await server.transcribe(clip.samples, speech: speech)
        }
        feed = ClipFeed(sides: sides, early: !begins.whisper ? nil : EarlyStart(usesWhisper: { true }, begin: { clip in
            Early(text: Task(priority: .userInitiated) { try await text(of: clip) })
        }))
        worker = Task { [feed] in
            SpeechCheck.warmUp()
            var failure: (any Error)?
            for await clip in feed.clips {
                let start = ContinuousClock.now
                defer { feed.done(clip, since: start) }
                guard !clip.isLull else { continue }
                do {
                    // What was begun in time stands, unless it failed.
                    let early = await (clip.early as? Early)?.text.result
                    let text = if case .success(let text)? = early { text } else { try await text(of: clip) }
                    if let text, !text.isEmpty {
                        onUpdate(.init(text: text, isFinal: true, began: clip.began, ended: clip.ended, language: language))
                    }
                } catch { failure = error }  // One bad clip should not end the transcript.
            }
            if let failure { throw failure }
        }
    }

    func feed(_ buffer: AVAudioPCMBuffer) throws { try feed.add(buffer) }

    var backlog: Backlog { feed.backlog }

    func finish() async throws {
        feed.finish()
        try await worker.value
    }
}
