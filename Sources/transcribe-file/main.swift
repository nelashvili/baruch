import AVFoundation
import Foundation
import Synchronization
import BaruchCore

// Usage: transcribe-file <automatic|english|hebrew> <audio file> [Whisper model to use instead of the default engine]
// Feeds the file at real-time speed, like a live call, and prints timings to stderr.
// --two-sides transcribes it twice at once, like a call in which both sides talk all the time.
// --expects-english or --expects-hebrew goes with automatic: what the user picked for the notes.
// --late begins on a clip only when it has ended, to compare texts and times with the early start.
// --times prints when each line began and ended in the file, in seconds, before its text. Not with --fast.
// --fast feeds it as quickly as the engine takes it.
let isFast = CommandLine.arguments.contains("--fast")
let printsTimes = CommandLine.arguments.contains("--times")
let hasTwoSides = CommandLine.arguments.contains("--two-sides")
var begins = EarlyStart.Switches()
if CommandLine.arguments.contains("--late") { (begins.apple, begins.whisper) = (false, false) }
let expected = CallLanguage.allCases.first { CommandLine.arguments.contains("--expects-\($0.rawValue)") }
let args = CommandLine.arguments.filter { !$0.hasPrefix("--") }
guard args.count == 3 || args.count == 4, let choice = LanguageChoice(rawValue: args[1]) else {
    FileHandle.standardError.write(Data("usage: transcribe-file <automatic|english|hebrew> <audio file> [whisper model]\n".utf8))
    exit(2)
}
let file = try AVAudioFile(forReading: URL(fileURLWithPath: args[2]))
let began = ContinuousClock.now
@Sendable func log(_ s: String) {
    let t = (ContinuousClock.now - began) / .seconds(1)
    FileHandle.standardError.write(Data((String(format: "[%6.2fs] ", t) + s + "\n").utf8))
}
let engine = if args.count == 4 {
    try await TranscriptionEngine(language: choice.fixed ?? .english, whisperModel: URL(fileURLWithPath: args[3]))
} else {
    try await TranscriptionEngine(choice: choice, expected: expected, begins: begins) { log("language: \($0.label)") }
}
/// When the file began to play.
let played = Mutex(Date())
let transcriber = try await engine.makeTranscriber { change in
    log("draft " + (change.draft?.text ?? "-") + (change.isLineNext ? " (its line is next)" : ""))
} onUpdate: { update in
    log((update.isFinal ? "FINAL " : "  ... ") + update.text)
    guard update.isFinal else { return }
    if printsTimes, let from = update.began, let to = update.ended {
        let start = played.withLock { $0 }
        print(String(format: "%.2f\t%.2f\t", from.timeIntervalSince(start), to.timeIntervalSince(start)), terminator: "")
    }
    print(update.text)
}
let other = hasTwoSides ? try await engine.makeTranscriber(onUpdate: { _ in }) : nil
log("ready, engine: \(engine.name)")
let audioBegan = ContinuousClock.now
played.withLock { $0 = Date() }
let chunk = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
while file.framePosition < file.length {
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk)!
    try file.read(into: buffer, frameCount: chunk)
    try transcriber.feed(buffer)
    try other?.feed(buffer)
    let fed = Double(file.framePosition) / file.processingFormat.sampleRate
    if !isFast { try await Task.sleep(until: audioBegan + .seconds(fed)) }
}
log(String(format: "audio ended, %.0f s of speech still to do, expected to take %.0f s", transcriber.backlog.sound, transcriber.backlog.timeLeft))
try await transcriber.finish()
try await other?.finish()
engine.stop()
log("done")
