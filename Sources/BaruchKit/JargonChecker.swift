import BaruchBlood
import BaruchCore
import BaruchNotes
import Foundation

/// Has the AI find the tech words in a call that `BloodJargon` can't tell by their sound. It asks about a few lines at a time, some lines behind the
/// talk, and nothing waits for it but the end of the call, for a moment. When to ask and what to take of a reply is in jargon_check.blood. One for
/// each call: what comes for a call that is over goes nowhere.
@MainActor
final class JargonChecker {
    struct Said {
        var id: Line.ID, text: String, isHebrew: Bool
        init(_ line: Line) { (id, text, isHebrew) = (line.id, line.text, line.language == .hebrew) }
    }

    /// Lines from the end that are looked at. The rest is dealt with, or stays as it is.
    static let most = 40
    private static let mostAtOnce = 3

    /// The last lines that are sure to stay, up to `most`.
    var lines: () -> [Said] = { [] }
    /// Who to ask, if that is right just now.
    var assistant: () -> PausingAssistant? = { nil }
    /// A line, the text that was sent, and what it should be.
    var rewrite: (Line.ID, String, String) -> Void = { _, _, _ in }

    private var done: Set<Line.ID> = []
    private var requests: [Int: Task<Void, Never>] = [:]
    private var last = 0
    private var isOver = false

    /// Asks if there are enough new lines.
    func check() {
        while requests.count < Self.mostAtOnce, let assistant = assistant(), !assistant.isPaused(.jargon) {
            let lines = lines()
            guard let next = BloodJargonCheck.next(lines.map { .init(text: "", isHebrew: $0.isHebrew, isDone: done.contains($0.id)) }, isOver: isOver) else { return }
            done.formUnion((next.passed + next.new).map { lines[$0].id })
            let new = next.new.map { lines[$0] }
            guard let request = JargonRequest(before: next.before.map { lines[$0].text }, new: new.map { .init(text: $0.text, isHebrew: $0.isHebrew) }) else { return }
            last += 1
            requests[last] = Task { [weak self, last] in
                // One that fails isn't tried again. The lines stay as they are.
                let texts = try? await request.ask(assistant)
                guard let self, requests.removeValue(forKey: last) != nil else { return }
                for (line, text) in zip(new, texts ?? []) { if let text { rewrite(line.id, line.text, text) } }
                check()
            }
        }
    }

    /// The call is over: asks about the lines that are left and waits for what is on its way, at most this long. What comes later is dropped.
    func finish(within limit: Duration) async {
        isOver = true
        check()
        let end = ContinuousClock.now + limit
        while !requests.isEmpty, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(50)) }
        stop()
    }

    /// Nothing comes of what is on its way. The next lines are asked about again.
    func callOff() {
        requests.values.forEach { $0.cancel() }
        requests = [:]
    }

    func stop() {
        callOff()
        assistant = { nil }
    }
}
