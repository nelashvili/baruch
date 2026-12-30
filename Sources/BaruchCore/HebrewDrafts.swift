import AVFoundation
import BaruchBlood
import Foundation

/// A change to the draft of one side of a call.
public struct DraftChange: Sendable {
    /// What to show now. Nil for nothing.
    public let draft: LiveDraft?
    /// When its speech began.
    public let began: Date?
    /// The finished line that takes the place of what was shown comes right after this.
    public let isLineNext: Bool
}

/// Shows Hebrew while it is spoken: Apple's engine writes a draft at once, until the finished line replaces it. For one side of
/// a call, once it is known to speak Hebrew. What to show is decided in Blood (drafts.blood).
///
/// Each clip gets engines of its own, which end with it: the Hebrew one writes the draft, and the English one shows whether it is
/// Hebrew at all, since English comes out of the first as nonsense. The live English preview stands still meanwhile. A draft is only a
/// nicety: if an engine can't start, or the core fails, there are none for the rest of the call, and all else goes on.
final class HebrewDrafts: @unchecked Sendable {
    /// With false there are no drafts.
    static let isOn = true

    /// An engine that writes words as they are spoken. Tests have their own.
    protocol Engine: Sendable {
        func feed(_ buffer: AVAudioPCMBuffer) throws
        func finish() async throws
        func cancel()
    }
    typealias Start = @Sendable (
        _ language: BloodDrafts.Engine, _ onListened: @escaping @Sendable (Double) -> Void, _ onHeard: @escaping @Sendable (Heard) -> Void
    ) async throws -> any Engine

    /// One clip, and the sound on its way to its engines.
    private struct Stretch {
        let from: Int
        /// The sound up to here was given to them.
        var given: Int
        let sound: AsyncStream<[Float]>.Continuation
    }

    private let onDraft: @Sendable (DraftChange) -> Void
    private let start: Start
    private let lock = NSLock()
    /// Nil without drafts.
    private var blood: BloodDrafts?
    private var isHebrew = false
    private var current: Stretch?
    /// Clips whose engines may still have something to say, by their number. After a change of language, two can begin at the same place.
    private var working: [Int: Task<Void, Never>] = [:]
    private var count = 0
    /// When the speech began that isn't settled, by where it is in the sound.
    private var beginnings: [(from: Int, at: Date)] = []
    private var shown: LiveDraft?

    init(blood: BloodDrafts? = HebrewDrafts.core(), start: @escaping Start = HebrewDrafts.apple, onDraft: @escaping @Sendable (DraftChange) -> Void) {
        (self.blood, self.start, self.onDraft) = (blood, start, onDraft)
    }

    static func core() -> BloodDrafts? {
        guard usesBlood, isOn else { return nil }
        do { return try BloodDrafts() } catch {
            logFailure(of: "drafts", error)
            return nil
        }
    }

    static let apple: Start = { language, onListened, onHeard in
        try await AppleTranscriber.start(language: language == .hebrew ? .hebrew : .english, mode: .preview, onListened: language == .english ? onListened : nil, onHeard: onHeard)
    }

    /// Whether this side is now known to speak Hebrew.
    func speaks(hebrew: Bool) {
        lock.withLock {
            guard hebrew != isHebrew, blood != nil else { return }
            isHebrew = hebrew
            if !hebrew { stopEngines() }
            ask { try $0.speaks(hebrew: hebrew) }
            show()
        }
    }

    /// Someone speaks. `sound` is the clip so far, from its first sample at `from`, with what was given before.
    func hear(_ sound: [Float], from: Int) {
        lock.withLock {
            guard isHebrew, blood != nil else { return }
            if current?.from != from {
                endClip()
                current = begin(from: from, seconds: Double(sound.count) / Double(ClipCutter.rate))
            }
            ask { try $0.speech(from: from) }
            guard let given = current?.given, from + sound.count > given else { return }
            current?.sound.yield(Array(sound[(given - from)...]))
            current?.given = from + sound.count
        }
    }

    /// The clip was cut, so its engines only have to finish.
    func cut() { lock.withLock { endClip() } }

    /// A clip that ends at `end` is done. With `hasLine` its line comes right after this.
    func settle(through end: Int, hasLine: Bool) {
        lock.withLock {
            guard let settled = ask({ try $0.settle(through: end, hasLine: hasLine) }) else { return }
            beginnings.removeAll { $0.from < end }
            show(isLineNext: settled == .replaced)
        }
    }

    /// The call is over.
    func end() {
        lock.withLock {
            stopEngines()
            ask { try $0.end() }
            show()
            blood = nil
        }
    }

    // MARK: With the lock

    private func begin(from: Int, seconds: Double) -> Stretch {
        let (sounds, sound) = AsyncStream.makeStream(of: [Float].self)
        beginnings.append((from, Date().addingTimeInterval(-seconds)))
        count += 1
        let number = count
        working[number] = Task { [weak self, start] in
            do {
                let hebrew = try await start(.hebrew, { _ in }) { [weak self] in self?.heard($0, by: .hebrew, from: from, in: number) }
                let english: any Engine
                do {
                    english = try await start(.english, { [weak self] in self?.listened($0, from: from, in: number) }) { [weak self] in
                        self?.heard($0, by: .english, from: from, in: number)
                    }
                } catch {
                    hebrew.cancel()
                    throw error
                }
                await withTaskCancellationHandler {
                    for await part in sounds {
                        try? hebrew.feed(.mono16k(part))
                        try? english.feed(.mono16k(part))
                    }
                    guard !Task.isCancelled else { return }
                    async let end: Void? = try? hebrew.finish()
                    // Only now all of a short clip was listened to. If it fails, it says nothing about the clip.
                    if (try? await english.finish()) != nil { self?.listened(.infinity, from: from, in: number) }
                    _ = await end
                } onCancel: {
                    hebrew.cancel()
                    english.cancel()
                }
            } catch {
                if !Task.isCancelled { self?.giveUp() }
            }
            self?.isDone(number)
        }
        return Stretch(from: from, given: from, sound: sound)
    }

    private func endClip() {
        current?.sound.finish()
        current = nil
    }

    private func stopEngines() {
        // First, or one could still take the end of its sound for the end of its clip.
        working.values.forEach { $0.cancel() }
        working = [:]
        endClip()
        beginnings = []
    }

    private func show(isLineNext: Bool = false) {
        // Without the core there is nothing to show.
        let now = ask { try $0.shown() } ?? nil
        guard now != shown || isLineNext else { return }
        shown = now
        onDraft(DraftChange(draft: now, began: now == nil ? nil : beginnings.first?.at, isLineNext: isLineNext))
    }

    /// What the core says, or nil once it failed.
    @discardableResult private func ask<Answer>(_ question: (BloodDrafts) throws -> Answer) -> Answer? {
        guard let blood else { return nil }
        do { return try question(blood) } catch {
            logFailure(of: "drafts", error)
            dropAll()
            return nil
        }
    }

    private func dropAll() {
        blood = nil
        stopEngines()
        guard shown != nil else { return }
        shown = nil
        onDraft(DraftChange(draft: nil, began: nil, isLineNext: false))
    }

    // MARK: From the engines

    private func listened(_ seconds: Double, from: Int, in number: Int) {
        lock.withLock {
            guard working[number] != nil else { return }
            ask { try $0.listened(from: from, seconds: seconds) }
            show()
        }
    }

    private func heard(_ heard: Heard, by engine: BloodDrafts.Engine, from: Int, in number: Int) {
        lock.withLock {
            guard working[number] != nil else { return }
            ask { try $0.heard(by: engine, from: from, isDone: heard.isFinal, heard.pieces.map { .init(text: $0.text, start: $0.start, confidence: $0.confidence) }) }
            show()
        }
    }

    private func giveUp() { lock.withLock { dropAll() } }
    private func isDone(_ number: Int) { lock.withLock { working[number] = nil } }
}

extension AppleTranscriber: HebrewDrafts.Engine {}
