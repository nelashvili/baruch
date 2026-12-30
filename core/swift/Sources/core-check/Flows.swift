import BaruchBlood
import CBaruchCore

/// Goes on with the ready processes from what was saved. The flows behind the lookups keep nothing in the core: FlowsInBothLanguages makes them trap.
func checkFlows() throws -> Bool {
    var isRight = true
    func expect(_ holds: Bool, _ what: String) { print(holds ? "ok  " : "FAIL", what); isRight = isRight && holds }

    func saved(_ save: (UnsafeMutablePointer<UInt8>?, Int) -> Int64) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: Int(try checked { save(nil, 0) }))
        let size = bytes.count
        _ = try bytes.withUnsafeMutableBufferPointer { out in try checked { save(out.baseAddress, size) } }
        return bytes
    }

    let ready = try checked { baruch_ready_new(4) }
    let model = Array("sonnet".utf8), command = Array("answer".utf8)
    var id: UInt64 = 0, job: UInt32 = 0
    _ = baruch_ready_keep(ready, 0, 0, model, model.count, 0, false, command, command.count)
    expect(baruch_ready_next(ready, &id, &job) == 1 && id == 1, "one is started for the answers")
    _ = baruch_ready_started(ready, 0, id)
    let waiting = try saved { baruch_ready_save(ready, $0, $1) }
    let other = try checked { baruch_ready_load(waiting, waiting.count) }
    _ = baruch_ready_take(other, 1, 0, model, model.count, 0, false, command, command.count)
    expect(baruch_ready_next(other, &id, &job) == 3 && id == 1, "after loading, the one that waits is still found")
    expect(baruch_ready_next(other, &id, &job) == 1 && id == 2, "and the next one is started")
    for handle in [ready, other] { _ = baruch_ready_free(handle) }
    return isRight
}
