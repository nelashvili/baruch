import BaruchBlood

/// That the live rules answer through C as they do in the core's own tests, which have all the cases.
func checkLive() throws -> Bool {
    var isRight = true
    func expect(_ holds: Bool, _ what: String) { print(holds ? "ok  " : "FAIL", what); isRight = isRight && holds }

    let echoes = try BloodEchoes()
    for i in 0..<200 {
        let time = Double(i) / 10...Double(i + 1) / 10
        try echoes.heard(isThem: false, time, level: 0.1)
        try echoes.heard(isThem: true, time, level: i < 50 ? 0.02 : 0)
    }
    expect(try echoes.decide(spoken: 10...12, finished: 13, now: 13, microphoneOnly: false) == .noEcho, "a line in silence is no echo")
    expect(try echoes.decide(spoken: 6...8, finished: 9, now: 9, microphoneOnly: false) == .hold(until: 12), "one near their sound waits")
    expect(try echoes.decide(spoken: nil, finished: 13, now: 13, microphoneOnly: false) == .hold(until: 16), "one without times waits")
    expect(try echoes.decide(spoken: nil, finished: 13, now: 16, microphoneOnly: false) == .handOn, "and goes on after three seconds")
    expect(try echoes.decide(spoken: 10...12, finished: 13, now: 13, microphoneOnly: true) == .waitForVoice(until: 16), "with only the microphone it waits for its voice")

    let drafts = try BloodDrafts()
    try drafts.speaks(hebrew: true)
    try drafts.speech(from: 0)
    try drafts.heard(by: .hebrew, from: 0, isDone: true, [.init(text: "בוקר ", start: 0, confidence: 0.38), .init(text: "טוב ", start: 0.4, confidence: 0.89)])
    try drafts.heard(by: .hebrew, from: 0, isDone: false, [.init(text: "\u{200F}תודה", start: nil, confidence: nil)])
    expect(try drafts.shown() == nil, "a draft waits for the English engine")
    try drafts.listened(from: 0, seconds: 2.3)
    try drafts.heard(by: .english, from: 0, isDone: false, [.init(text: "Boker", start: 0, confidence: nil)])
    expect(try drafts.shown()?.text == "בוקר טוב תודה", "a draft shows")
    expect(try drafts.settle(through: 48_000, hasLine: true) == .replaced, "its line replaces it")
    try drafts.heard(by: .hebrew, from: 0, isDone: false, [.init(text: "בוקר טוב תודה", start: 0, confidence: nil)])
    expect(try drafts.shown() == nil, "and it doesn't come back")

    return isRight
}
