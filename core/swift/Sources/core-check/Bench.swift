import BaruchBlood
import Foundation
import SwiftOriginals

/// Memory that counts against the process, as Activity Monitor shows it.
func residentBytes() -> Int {
    var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
}

func microseconds(_ work: () throws -> Void) rethrows -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    try work()
    return Double(DispatchTime.now().uptimeNanoseconds - start) / 1000
}

struct Times: Encodable {
    let calls: Int, median, p99, max, mean: Double
    init(_ times: [Double]) {
        let sorted = times.sorted()
        calls = sorted.count
        median = sorted[calls / 2]
        p99 = sorted[calls * 99 / 100]
        max = sorted[calls - 1]
        mean = sorted.reduce(0, +) / Double(calls)
    }
}

struct Run: Encodable { let load: Double, micros: [String: Times] }

/// What a line of a call can be; the rest of the recorded texts are there to break things.
func usualLines(in folder: URL) throws -> [QuestionCase] {
    try lines(folder.appending(path: "question-detector.jsonl"), as: QuestionCase.self)
        .filter { (10...400).contains($0.text.utf8.count) && ["english", "hebrew"].contains($0.language) }
}

/// Two hours of clips.
func longestCall(in folder: URL) throws -> VoicesCase {
    try lines(folder.appending(path: "voice-groups.jsonl"), as: VoicesCase.self).max { $0.clips.count < $1.clips.count }!
}

func original(_ item: QuestionCase) -> Int {
    QuestionDetector.originalQuestion(in: item.text, language: .init(rawValue: item.language)!, userName: item.userName)?.utf8.count ?? 0
}

extension BloodQuestions {
    func find(_ item: QuestionCase) throws -> Int {
        try question(in: item.text, isHebrew: item.language == "hebrew", userName: item.userName)?.utf8.count ?? 0
    }
}

/// One run. Each input goes to both languages before the next, in turns, so that other work on this Mac slows both alike.
func bench(with folder: URL) throws {
    let questions = try lines(folder.appending(path: "question-detector.jsonl"), as: QuestionCase.self)
    let usual = try usualLines(in: folder)
    let long = questions.filter { $0.text.utf8.count > 400 }
    let detector = try BloodQuestions()
    var loads = [0.0, 0, 0]
    getloadavg(&loads, 3)
    var micros: [String: Times] = [:], sink = 0

    for (name, items, passes) in [("question", usual, 5), ("longQuestion", long, 3)] {
        for item in items { sink += try original(item) + detector.find(item) }
        var swiftTimes: [Double] = [], bloodTimes: [Double] = []
        for pass in 0..<passes {
            for item in items {
                if pass % 2 == 0 { swiftTimes.append(microseconds { sink += original(item) }) }
                bloodTimes.append(try microseconds { sink += try detector.find(item) })
                if pass % 2 == 1 { swiftTimes.append(microseconds { sink += original(item) }) }
            }
        }
        micros[name + ".swift"] = Times(swiftTimes)
        micros[name + ".blood"] = Times(bloodTimes)
    }

    let call = try longestCall(in: folder)
    let clips = call.clips.map { ($0.floats, $0.seconds.value) }
    var swiftTimes: [Double] = [], bloodTimes: [Double] = []
    for _ in 0..<5 {
        var groups = call.swift()
        let ported = try call.blood()
        for (clip, seconds) in clips {
            swiftTimes.append(microseconds { sink += groups.add(clip, seconds: seconds) ?? 0 })
            bloodTimes.append(try microseconds { sink += try ported.add(clip, seconds: seconds) ?? 0 })
        }
    }
    micros["voice.swift"] = Times(swiftTimes)
    micros["voice.blood"] = Times(bloodTimes)

    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    print(String(decoding: try encoder.encode(Run(load: loads[0], micros: micros)), as: UTF8.self))
    if sink == 0 { print("nothing was found") }
}

/// How much memory 100,000 calls leave behind.
func memory(with folder: URL) throws {
    let usual = try usualLines(in: folder)
    let call = try longestCall(in: folder)
    let clips = call.clips.map { ($0.floats, $0.seconds.value) }
    let detector = try BloodQuestions()
    var growth: [String: Int] = [:], sink = 0
    func grow(_ name: String, _ work: (Int) throws -> Void) rethrows {
        for i in 0..<2000 { try autoreleasepool { try work(i) } }
        let start = residentBytes()
        for i in 0..<100_000 { try autoreleasepool { try work(i) } }
        growth[name] = (residentBytes() - start) / 1024
    }
    try grow("question.blood") { sink += try detector.find(usual[$0 % usual.count]) }
    grow("question.swift") { sink += original(usual[$0 % usual.count]) }
    let ported = try call.blood()
    try grow("voice.blood") { sink += try ported.add(clips[$0 % clips.count].0, seconds: clips[$0 % clips.count].1) ?? 0 }
    var groups = call.swift()
    grow("voice.swift") { sink += groups.add(clips[$0 % clips.count].0, seconds: clips[$0 % clips.count].1) ?? 0 }
    try grow("newVoices.blood") { _ in sink += try call.blood().add(clips[0].0, seconds: 5) ?? 0 }

    print(String(decoding: try JSONEncoder().encode(growth), as: UTF8.self))
    if sink == 0 { print("nothing was found") }
}

/// The first call in a process, which compiles the patterns, and the one after it. This line goes past most of them.
func cold(_ language: String) throws {
    let line = "שלחתי את הדוח אתמול"
    let before = residentBytes()
    var times: [String: Double] = [:]
    if language == "swift" {
        times["first"] = microseconds { _ = QuestionDetector.originalQuestion(in: line, language: .hebrew, userName: "Sam") }
        times["second"] = microseconds { _ = QuestionDetector.originalQuestion(in: line, language: .hebrew, userName: "Sam") }
    } else {
        var detector: BloodQuestions?
        times["first"] = try microseconds {
            detector = try BloodQuestions()
            _ = try detector!.question(in: line, isHebrew: true, userName: "Sam")
        }
        times["second"] = try microseconds { _ = try detector!.question(in: line, isHebrew: true, userName: "Sam") }
    }
    times["memoryKB"] = Double(residentBytes() - before) / 1024
    print(String(decoding: try JSONEncoder().encode(times), as: UTF8.self))
}
