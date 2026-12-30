import BaruchBlood
import Foundation
import SwiftOriginals
import Synchronization

/// The same numbers on every run.
struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Words that the patterns name or nearly name, and characters that are easy to get wrong.
private let words = """
    what how why when where which who whose is are was were do does did can could will would should has have had am might n't 's 're 'd 'll \
    What's how's who’d isn’t don't it's it’s you your we they he she i there this that the anyone much many long often far soon come ? ? ? . , ! 。 ？ ！ \
    and so but okay ok well um uh uhm er now then because or just also curious wondering wonder asking question about not clear sure if whether \
    guys folks tell me us walk through give an idea describe share explain to help understand i'm love like want hear know any update thoughts \
    let's design a cache remind works for right correct no yeah happy with everybody asked asks keeps no_idea matter doesn't doesn’t him her them \
    sam Sam SAM thanks hi hey hello morning bye welcome thank going screen see how_are_you \
    האם למה מדוע איך מתי איפה איזה מה מי במה כמה זמן עולה תוכל תגיד לי לנו לספר יש מצב או זה לא ברור הבנתי אתה את אתם יכול יודע לך לכם \
    המחיר שלך שלכם מתאים נוח אפשר לקבל אשמח לשמוע דעתך קרה עדכון בעד נגד קיבלת שלחתם נוכל אומר ש שאתה ולמה ומה אז ו אוקיי רגע תודה שלום היי \
    שומעים אותי רואים המסך שלומך נשמע שאל שאלה אמרו לא יודע נועם נעם אה אהה אמ יוסי \
    é É e\u{301} שׁ ש\u{5C1} \u{FB2A} ח\u{5B7} İ ß Σ ς ñ 漢 字 かな カ ก 한국 ² ٣ १ _ ‿ - – — : ; · ׳ ״ \" ' ’ ‘ ( ) … 👍 👍🏽 👨‍👩‍👧 🇮🇱 1\u{FE0F}\u{20E3} \
    \u{200B} \u{200D} \u{200E} \u{200F} \u{AD} \u{FEFF} \u{301} ?\u{301} ’\u{301} '\u{301} .\u{301} \u{85} \u{A0} \u{2028} \u{3000} \u{600} א ת ת\u{5BC}
    """.split(separator: " ").map { $0.replacingOccurrences(of: "_", with: " ") } + ["\n", "\r\n", "\r", "\t", "\u{B}"]
private let phrases = ["can you hear me", "do you see the screen", "how are you", "how's it going", "מה נשמע", "it was like what", "no idea why", "any luck", "the the", "that, that", "uh, "]
private let separators = [" ", " ", " ", " ", " ", " ", " ", " ", " ", ", ", ", ", "", "  ", ". ", "? ", "\n", "-", "'"]
private let names = ["", "", "Sam Reyes", "sam", "נעם ברק", "נועם", "José Díaz", "Jose\u{301}", "יוסי", "ח\u{5B7}יים", "S", " Sam", "é", "漢字", "O'Neil", "İlker", "ת\u{5BC}ום", "שׁיר"]

private func madeUpText(_ dice: inout Dice) -> String {
    var text = ""
    for _ in 0..<Int.random(in: 1...14, using: &dice) {
        text += Int.random(in: 0..<12, using: &dice) == 0 ? phrases.randomElement(using: &dice)! : words.randomElement(using: &dice)!
        text += separators.randomElement(using: &dice)!
        if Int.random(in: 0..<8, using: &dice) == 0, let name = names.randomElement(using: &dice) { text += name + " " }
    }
    return text
}

func checkRandom(count: Int) throws -> Bool {
    // Swift checks each code point where words, sentences, names and accents would notice it.
    let places: [@Sendable (Character) -> String] = [
        { "x\($0)what is it" }, { "it\($0)" + "how are you" }, { "how are you\($0)doing" }, { "how are you'\($0) then" }, { "\($0)'how are you doing" }, { "the\($0) the\($0) what is" }, { "ok\($0)?" },
        { "well then \($0)" }, { "no \($0)sam\($0) ok" }, { "\($0)\($0)\($0) abc" }, { "ש\($0)ש איך" }, { "we don’\($0)t know (what \($0)is it) you" },
    ]
    let chunks = 3
    let wrong = Mutex(0), done = Mutex(0), newer = Mutex(0)
    @Sendable func compare(_ detector: BloodQuestions, _ text: String, _ language: NotesLanguage, _ name: String) {
        let want = QuestionDetector.originalQuestion(in: text, language: language, userName: name)
        let got = Result { try detector.question(in: text, isHebrew: language == .hebrew, userName: name) }
        done.withLock { $0 += 1 }
        if case .success(let got) = got, isSame(got, want) { return }
        if text.unicodeScalars.contains(where: { $0.properties.generalCategory == .unassigned }) { return newer.withLock { $0 += 1 } }
        let number = wrong.withLock { $0 += 1; return $0 }
        if number <= 40 {
            let points = text.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")
            print("MISMATCH \(language) name \(name.debugDescription) \(text.debugDescription) [\(points)]\n  swift \(want.debugDescription)\n  blood \(got)")
        }
    }
    DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
        let detector = try! BloodQuestions()
        var dice = Dice(state: UInt64(chunk))
        for _ in 0..<count / chunks {
            compare(detector, madeUpText(&dice), Bool.random(using: &dice) ? .hebrew : .english, names.randomElement(using: &dice)!)
        }
    }
    let texts = (done.withLock { $0 }, wrong.withLock { $0 })
    print("made-up text: \(texts.0) cases, \(texts.1) mismatches")
    DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
        let detector = try! BloodQuestions()
        for value in stride(from: UInt32(chunk), through: 0x10FFFF, by: chunks) {
            // The rest of planes 4 to 16 is unassigned or private, and all alike.
            guard value < 0x40000 || value % 0x1000 < 0x200, let scalar = Unicode.Scalar(value) else { continue }
            for place in places { compare(detector, place(Character(scalar)), .hebrew, "\(scalar)\(scalar)\(scalar)") }
        }
    }
    print("every code point: \(done.withLock { $0 } - texts.0) cases, \(wrong.withLock { $0 } - texts.1) mismatches, \(newer.withLock { $0 }) more on code points this Swift's Unicode doesn't have yet")

    var dice = Dice(state: 99), clips = 0, wrongCalls = 0
    for _ in 0..<2000 {
        let size = [1, 3, 8, 192, 256].randomElement(using: &dice)!, people = Int.random(in: 1...8, using: &dice)
        let centers = (0..<people).map { _ in (0..<size).map { _ in Float.random(in: -1...1, using: &dice) } }
        let noise = Float.random(in: 0...2, using: &dice), join = Float.random(in: 0...1, using: &dice), merge = Float.random(in: 0.2...1, using: &dice), most = Int.random(in: 0...12, using: &dice)
        let blood = try BloodVoices(joinAt: join, mergeAt: merge, most: most)
        var swift = VoiceGroups(settings: .init(joinAt: join, mergeAt: merge, most: most))
        var isRight = true
        for _ in 0..<60 {
            let clip = centers.randomElement(using: &dice)!.map { $0 + noise * Float.random(in: -1...1, using: &dice) }
            let seconds = Double.random(in: 0...14, using: &dice)
            clips += 1
            isRight = try blood.add(clip, seconds: seconds) == swift.add(clip, seconds: seconds) && isRight
        }
        let voices = try blood.voices()
        isRight = isRight && voices.map(\.id) == swift.voices.map(\.id) && voices.map(\.seconds) == swift.voices.map(\.seconds)
        isRight = isRight && voices.map(\.direction) == swift.voices.map(\.direction)
        if !isRight { wrongCalls += 1 }
    }
    print("made-up voices: 2000 calls, \(clips) clips, \(wrongCalls) calls that differ in any bit")
    return wrong.withLock { $0 } + wrongCalls == 0
}
