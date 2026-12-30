import BaruchBlood
import CBaruchCore
import CTraps

func checkTrap() throws -> Bool {
    var isRight = true
    func expect(_ holds: Bool, _ what: String) { print(holds ? "ok  " : "FAIL", what); isRight = isRight && holds }

    let voices = try BloodVoices()
    expect(try voices.add([1, 0], seconds: 5) == 1, "a call before the trap works")
    do {
        _ = try checked { baruch_test_trap(voices.handle) }
        expect(false, "the trap is reported")
    } catch {
        expect(error.code != 0, "the trap is reported: code \(error.code), \(error.description)")
    }
    let after = Result { try voices.add([1, 0], seconds: 5) }
    print("     the handle it happened on: \(after)")
    let other = try BloodVoices()
    expect(try other.add([1, 0], seconds: 5) == 1, "a new handle works")
    expect(baruch_core_last_trap_code() == 0, "the trap code is 0 again")
    let detector = try BloodQuestions()
    expect(try detector.question(in: "What does it cost?", isHebrew: false) == "What does it cost?", "another part works")
    // Swift itself would crash on this: a clip of another length joins a full set.
    let full = try BloodVoices(most: 1)
    _ = try full.add([1, 0, 0], seconds: 5)
    expect(try full.add([1, 0], seconds: 5) == nil, "a clip with a shorter embedding gets no voice, without a trap")
    let start = residentBytes()
    for _ in 0..<10_000 {
        let broken = try BloodVoices()
        _ = try broken.add([Float](repeating: 1, count: 256), seconds: 5)
        _ = try? checked { baruch_test_trap(broken.handle) }
    }
    print("     10,000 more traps: memory grew by \((residentBytes() - start) / 1024) KB")
    expect(try BloodVoices().add([1, 0], seconds: 5) == 1, "a new handle works after them")
    return isRight
}
