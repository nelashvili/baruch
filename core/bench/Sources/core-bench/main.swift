import BenchKit
import Foundation
import SwiftCore

// Measures QuestionDetector and VoiceGroups on the recorded cases, which it also checks, and prints JSON.
//
//   core-bench FIXTURES [--runs 5] [--quiet-load 4] [about=value ...]
//       FIXTURES is core/fixtures. Repeats everything until that many runs had a load average below the limit, at most
//       three times as many. The summary is of those quiet runs. about=value pairs go into the output as they are.
//   core-bench start | first english|hebrew | memory TALK
//       One measurement that needs a new process. The first form runs these itself.

struct Question: Decodable { var text: String, language: NotesLanguage, userName: String, question: String? }

struct Scenario: Decodable {
    struct Settings: Decodable { var joinAt: Float, joinLongAt: Float, shortest: Double, starts: Double, mergeAt: Float, most: Int }
    struct Clip: Decodable { var embedding: [Float], seconds: Double, voice: Int? }
    struct Voice: Decodable { var id: Int, seconds: Double, direction: [Float] }
    var settings: Settings, clips: [Clip], voices: [Voice], current: [String: Int]

    var groups: VoiceGroups {
        VoiceGroups(settings: .init(joinAt: settings.joinAt, joinLongAt: settings.joinLongAt, shortest: settings.shortest,
                                    starts: settings.starts, mergeAt: settings.mergeAt, most: settings.most))
    }
    var holds: Bool {
        var groups = groups
        for clip in clips where groups.add(clip.embedding, seconds: clip.seconds) != clip.voice { return false }
        return groups.voices.map(\.id) == voices.map(\.id) && groups.voices.map(\.seconds) == voices.map(\.seconds)
            && groups.voices.map(\.direction) == voices.map(\.direction) && current.allSatisfy { groups.current(Int($0)!) == $1 }
    }
}

struct Run: Encodable { var loadBefore: Double, loadAfter: Double, isQuiet: Bool, metrics: Metrics }
struct Spread: Encodable { var median: Double, lowest: Double, highest: Double }
struct Output: Encodable { var about: [String: String], runs: [Run], summary: [String: Spread] }

func lines<T: Decodable>(_ type: T.Type, in file: String) throws -> [T] {
    let decoder = JSONDecoder()
    decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
    return try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map { try decoder.decode(type, from: Data($0.utf8)) }
}

/// Starts a program and gives what it printed.
func child(_ program: URL, _ arguments: [String]) throws -> Data {
    let process = Process(), output = Pipe()
    (process.executableURL, process.arguments, process.standardOutput) = (program, arguments, output)
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
    return data
}

func median(_ numbers: [Double]) -> Double {
    let sorted = numbers.sorted(), middle = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
}

func measure(questions: [Question], scenarios: [Scenario], talk: String) throws -> Metrics {
    var metrics: Metrics = [:]
    let me = URL(filePath: CommandLine.arguments[0]).standardizedFileURL

    // What people say, apart from the very long lines, which no recognizer writes.
    for (name, set) in [("questions", questions.filter { $0.text.count <= 400 }), ("long_lines", questions.filter { $0.text.count > 400 })] {
        let passes = name == "questions" ? 10 : 20
        var times: [UInt64] = [], ofText = [[UInt64]](repeating: [], count: set.count)
        for pass in -2..<passes {  // The first two only warm up.
            for (index, item) in set.enumerated() {
                let start = now()
                let found = QuestionDetector.find(item.text, item.language, item.userName)
                let time = now() - start
                use(found)
                if pass >= 0 { times.append(time); ofText[index].append(time) }
            }
        }
        metrics.merge(summary(name, times)) { $1 }
        // Steadier than the slowest call, which is mostly the system doing something else.
        metrics["\(name).slowest_text_median_us"] = ofText.map { $0.sorted()[$0.count / 2] }.max().map { Double($0) / 1000 }
    }

    for (name, scenario) in [("voices_two_hours", scenarios[0]), ("voices_full", scenarios[1])] {
        var times: [UInt64] = []
        for pass in -2..<20 {
            var groups = scenario.groups
            for clip in scenario.clips {
                let start = now()
                let voice = groups.add(clip.embedding, seconds: clip.seconds)
                let time = now() - start
                use(voice)
                if pass >= 0 { times.append(time) }
            }
            use(groups)
        }
        metrics.merge(summary(name, times)) { $1 }
    }

    // New processes, 15 of each.
    var starts: [UInt64] = [], firsts: [String: [UInt64]] = [:]
    for _ in 0..<15 {
        let start = now()
        starts.append(try JSONDecoder().decode(UInt64.self, from: child(me, ["start"])) - start)
        for language in ["english", "hebrew"] {
            let times = try JSONDecoder().decode([UInt64].self, from: child(me, ["first", language]))
            firsts["first_\(language)", default: []].append(times[0])
            firsts["second_\(language)", default: []].append(times[1])
        }
    }
    metrics.merge(summary("start_up", starts)) { $1 }
    for (name, times) in firsts { metrics.merge(summary(name, times)) { $1 } }
    metrics.merge(try JSONDecoder().decode(Metrics.self, from: child(me, ["memory", talk]))) { $1 }

    let notes = me.deletingLastPathComponent().appending(path: "notes-bench")
    if FileManager.default.fileExists(atPath: notes.path) {
        metrics.merge(try JSONDecoder().decode(Metrics.self, from: child(notes, [talk]))) { $1 }
    }
    return metrics
}

/// A two-hour call through both: each line looked at, and each line's voice sorted.
func memoryOfACall(_ talk: String) throws -> Metrics {
    let lines = try twoHours(from: talk)
    // Clips made up on the spot, so that no big file is read first.
    var random = SystemRandomNumberGenerator()
    let people = (0..<6).map { _ in (0..<192).map { _ in Float.random(in: -1...1, using: &random) } }
    var watch = MemoryWatch()
    var groups = VoiceGroups(), found = 0
    for (index, line) in lines.enumerated() {
        if QuestionDetector.find(line.line.text, line.line.isHebrew ? .hebrew : .english, "Sam Reyes") != nil { found += 1 }
        let clip = people[index / 3 % 6].map { $0 + Float.random(in: -0.6...0.6, using: &random) }
        use(groups.add(clip, seconds: line.line.seconds))
        watch.look()
    }
    use(found)
    let metrics = watch.metrics("memory_core")
    use(groups)
    return metrics
}

hurry()
var arguments = Array(CommandLine.arguments.dropFirst())
@MainActor func option(_ name: String) -> Double? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    defer { arguments.removeSubrange(index...index + 1) }
    return Double(arguments[index + 1])
}

switch arguments.first {
case "start": print(now())
case "first":
    let isHebrew = arguments.last == "hebrew"
    let text = isHebrew ? "אנחנו מתחילים מחר בבוקר" : "We start tomorrow morning"  // No question, so all of the rules are tried.
    var times: [UInt64] = []
    for _ in 0..<2 {
        let start = now()
        let found = QuestionDetector.find(text, isHebrew ? .hebrew : .english, "")
        times.append(now() - start)
        use(found)
    }
    print(times)
case "memory" where arguments.count == 2: try printJSON(memoryOfACall(arguments[1]))
case let fixtures? where !fixtures.hasPrefix("-"):
    let wanted = Int(option("--runs") ?? 5), quiet = option("--quiet-load") ?? 4
    let questions = try lines(Question.self, in: fixtures + "/question-detector.jsonl")
    let scenarios = try lines(Scenario.self, in: fixtures + "/voice-groups.jsonl")
    let wrong = questions.count { QuestionDetector.find($0.text, $0.language, $0.userName) != $0.question } + scenarios.count { !$0.holds }
    guard wrong == 0 else {
        FileHandle.standardError.write(Data("\(wrong) recorded cases come out differently here.\n".utf8))
        exit(1)
    }

    let talk = FileManager.default.temporaryDirectory.appending(path: "core-bench-\(UUID().uuidString).txt")
    defer { try? FileManager.default.removeItem(at: talk) }
    var seen: Set<String> = []
    let said = questions.map(\.text).filter { $0.count <= 400 && $0.split(separator: " ").count > 3 && !$0.contains(where: \.isNewline) && seen.insert($0).inserted }
    try said.joined(separator: "\n").write(to: talk, atomically: true, encoding: .utf8)

    var runs: [Run] = []
    while runs.count(where: \.isQuiet) < wanted, runs.count < wanted * 3 {
        let before = load()
        let metrics = try measure(questions: questions, scenarios: scenarios, talk: talk.path)
        let after = load()
        runs.append(Run(loadBefore: before, loadAfter: after, isQuiet: max(before, after) < quiet, metrics: metrics))
        FileHandle.standardError.write(Data("run \(runs.count): load \(before), then \(after)\n".utf8))
        if after >= quiet, runs.count(where: \.isQuiet) < wanted { Thread.sleep(forTimeInterval: 30) }
    }
    let used = runs.contains(where: \.isQuiet) ? runs.filter(\.isQuiet) : runs
    var summary: [String: Spread] = [:]
    for name in used[0].metrics.keys {
        let numbers = used.compactMap { $0.metrics[name] }
        summary[name] = Spread(median: median(numbers), lowest: numbers.min()!, highest: numbers.max()!)
    }
    var about = Dictionary(arguments.dropFirst().compactMap { argument -> (String, String)? in
        let parts = argument.split(separator: "=", maxSplits: 1)
        return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
    }) { $1 }
    about["quietRuns"] = "\(used.count) of \(runs.count), load below \(quiet)"
    about["cases"] = "\(questions.count) questions, \(scenarios.count) voice scenarios, all as recorded"
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try encoder.encode(Output(about: about, runs: runs, summary: summary)), as: UTF8.self))
default:
    FileHandle.standardError.write(Data("usage: core-bench FIXTURES [--runs 5] [--quiet-load 4] [about=value ...]\n".utf8))
    exit(1)
}
