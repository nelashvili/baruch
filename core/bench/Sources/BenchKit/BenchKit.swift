import Foundation
#if os(Android)
import Android
#endif

/// Nanoseconds on a clock that every process shares.
public func now() -> UInt64 {
    #if canImport(Darwin)
    clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    #else
    var time = timespec()
    clock_gettime(CLOCK_MONOTONIC, &time)
    return UInt64(time.tv_sec) * 1_000_000_000 + UInt64(time.tv_nsec)
    #endif
}

/// Takes a result, so the optimizer can't leave out the work that made it.
@inline(never) @_optimize(none) public func use<T>(_ value: T) {}

/// Runs on the fast cores like the app's main thread, where the work is done in the app.
public func hurry() {
    #if canImport(Darwin)
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
    #endif
}

/// The average number of running threads in the last minute.
public func load() -> Double {
    #if canImport(Darwin)
    var loads = [0.0, 0, 0]
    return getloadavg(&loads, 3) > 0 ? loads[0] : -1
    #else
    let text = (try? String(contentsOfFile: "/proc/loadavg", encoding: .utf8)) ?? ""
    return text.split(separator: " ").first.flatMap { Double($0) } ?? -1
    #endif
}

/// Memory of this process in bytes: what counts against it now, and the most so far.
public func memory() -> (now: Double, most: Double) {
    #if canImport(Darwin)
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? (Double(info.phys_footprint), Double(info.ledger_phys_footprint_peak)) : (-1, -1)
    #else
    func field(_ name: String) -> Double {
        let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
        let line = status.split(separator: "\n").first { $0.hasPrefix(name) }
        return (line?.split(whereSeparator: \.isWhitespace).dropFirst().first.flatMap { Double($0) } ?? -1) * 1024
    }
    return (field("VmRSS:"), field("VmHWM:"))
    #endif
}

public typealias Metrics = [String: Double]

/// Median, slowest 1% (if there are enough) and slowest, in microseconds, of times in nanoseconds.
public func summary(_ name: String, _ times: [UInt64]) -> Metrics {
    let sorted = times.sorted()
    func at(_ part: Double) -> Double { Double(sorted[Int(Double(sorted.count - 1) * part)]) / 1000 }
    var metrics = ["\(name).median_us": at(0.5), "\(name).max_us": at(1)]
    if times.count >= 100 { metrics["\(name).p99_us"] = at(0.99) }
    return metrics
}

/// What memory did while work went on, in KB beyond what it was before.
public struct MemoryWatch {
    private let before = memory().now
    private var most = 0.0
    public init() {}
    public mutating func look() { most = max(most, memory().now) }
    public func metrics(_ name: String) -> Metrics {
        // Give what is freed late a moment.
        Thread.sleep(forTimeInterval: 1)
        let (after, whole) = memory()
        return ["\(name).peak_growth_kb": (max(most, after) - before) / 1024, "\(name).settled_growth_kb": (after - before) / 1024,
                "\(name).process_peak_kb": whole / 1024]
    }
}

/// The recorded lines that a call could have, with how long each takes to say.
public struct SpokenLine: Sendable {
    public var text: String, isHebrew: Bool
    public var seconds: Double { max(1, Double(text.split(separator: " ").count) / 2) }
}

/// Two hours of talk made of the texts in a file (see `writeTalk`), over and over, with a second between lines.
public func twoHours(from file: String) throws -> [(line: SpokenLine, start: Double)] {
    let texts = try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map(String.init)
    let lines = texts.map { SpokenLine(text: $0, isHebrew: $0.unicodeScalars.contains { ("א"..."ת").contains($0) }) }
    var result: [(SpokenLine, Double)] = [], time = 0.0
    while time < 7_200 {
        let line = lines[result.count % lines.count]
        result.append((line, time))
        time += line.seconds + 1
    }
    return result
}

public func printJSON(_ metrics: Metrics) throws {
    print(String(decoding: try JSONEncoder().encode(metrics), as: UTF8.self))
}
