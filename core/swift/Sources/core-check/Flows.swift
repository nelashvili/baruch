import BaruchBlood
import CBaruchCore
import CTraps

/// Saves both flows after each event, forces a trap, and goes on from what was saved.
func checkFlows() throws -> Bool {
    var isRight = true
    func expect(_ holds: Bool, _ what: String) { print(holds ? "ok  " : "FAIL", what); isRight = isRight && holds }

    typealias Action = baruch_core_c_LookupAction
    func actions(_ handle: UInt64) throws -> [(Action, String)] {
        var all: [(Action, String)] = [], text = [UInt8](repeating: 0, count: 1000)
        while true {
            var action = Action()
            let size = try checked { baruch_lookups_next(handle, &action, &text, text.count) }
            if action.what == 0 { return all }
            all.append((action, String(decoding: text[..<Int(size)], as: UTF8.self)))
        }
    }
    func saved(_ save: (UnsafeMutablePointer<UInt8>?, Int) -> Int64) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: Int(try checked { save(nil, 0) }))
        let size = bytes.count
        _ = try bytes.withUnsafeMutableBufferPointer { out in try checked { save(out.baseAddress, size) } }
        return bytes
    }

    let lookups = try checked { baruch_lookups_new(false) }
    _ = baruch_lookups_allowed(lookups, 0, true, true)
    _ = baruch_lookups_heard(lookups, 0, 5, false)
    _ = try actions(lookups)
    _ = baruch_lookups_tick(lookups, 1000)
    let choice = try actions(lookups)[0].0.id
    let state = try saved { baruch_lookups_save(lookups, $0, $1) }
    do {
        _ = try checked { baruch_lookups_test_trap(lookups) }
        expect(false, "the trap is reported")
    } catch { expect(error.code != 0, "the trap is reported: code \(error.code)") }
    expect(baruch_lookups_tick(lookups, 1100) == -1, "the handle it happened on can't be used")

    let again = try checked { baruch_lookups_load(state, state.count) }
    expect(again != 0, "what was saved (\(state.count) bytes) makes a new one")
    // The request that was on its way all along still finds its lookup.
    let query = Array("euro rate".utf8)
    _ = try checked { baruch_lookups_chosen(again, 2000, choice, 3, query, query.count, 6) }
    let next = try actions(again)
    expect(next.count == 1 && next[0].0.what == 7 && next[0].1 == "euro rate" && next[0].0.id > choice, "the lookup under way goes on")
    _ = try checked { baruch_lookups_chosen(again, 2100, choice, 3, query, query.count, 6) }
    expect(try actions(again).isEmpty, "a second reply to the same request is dropped")
    _ = baruch_lookups_tick(again, 26_000)
    let ended = try actions(again).map(\.0)
    expect(ended.map(\.what) == [8, 11] && ended[1].problem == 1, "a reply that was lost ends its lookup at the time limit")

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
    _ = baruch_lookups_free(again)
    return isRight
}
