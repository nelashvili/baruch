import Foundation

/// The same numbers for the same seed.
struct Chance {
    var state: UInt64
    init(_ seed: Int) {
        state = UInt64(truncatingIfNeeded: seed) &* 0xD134_2543_DE82_EF95 &+ 77
        state = next()
    }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func one<T>(_ all: [T]) -> T { all[below(all.count)] }
    mutating func happens(_ percent: Int) -> Bool { below(100) < percent }
    mutating func some<T>(_ all: [T], most: Int) -> [T] { (0..<below(most + 1)).map { _ in one(all) } }
}

/// What is said on the calls that are made up by chance. All of it is invented.
enum Talk {
    static let english = [
        "Hi, this is Dana from Northwind.", "Thanks, Tom, that helps a lot.", "What do you think about the new pricing?", "Can you tell us about yourself?",
        "Let me check when the renewal was agreed.", "I'll look up the contract tonight and send it.", "So what is the budget for next year?", "Yes.", "Okay, sounds good to me.",
        "We decided to move the launch to Thursday because the security review isn't done yet.", "How does the import of the old orders work, and who takes care of it?",
        "Maya, could you go through the open points from last week?", "I think we should talk to Rafi before we promise anything about the delivery.",
        "The renewal costs 4,200 a year and it ends on the third of March.", "Which version of Kubernetes do you run?", "And why is that?", "Right, and the second thing is hiring.",
        "Do you remember what we agreed with Blue Harbor about the discount?", "My name is Rafi and I run support.", "I'd say the biggest risk is the migration, not the interface 🙂.",
        "Could you walk me through how you would design a system that sends a million messages a day?", "Hmm", "Let's google what the rate is today.",
        "The report says that churn went down by 2.5% <in the last quarter>.", "Sure, I can do it by Friday.", "Where can I find the café's address?",
    ]
    static let hebrew = [
        "שלום, מדברת דנה מחברת צפון.", "תודה, תום, זה עוזר מאוד.", "מה דעתך על המחיר החדש?", "אתה יכול לספר לנו קצת על עצמך?", "כן.", "אוקיי, נשמע טוב.",
        "אני אבדוק מתי סיכמנו על החידוש.", "החלטנו לדחות את ההשקה ליום חמישי כי בדיקת האבטחה לא הסתיימה.", "כמה עולה החידוש לשנה הבאה?", "איך עובד הייבוא של ההזמנות הישנות?",
        "מאיה, תוכלי לעבור על הנקודות הפתוחות משבוע שעבר?", "קוראים לי רפי ואני אחראי על התמיכה.", "אני שולח את החוזה עד יום שישי.", "צריך לדבר עם Blue Harbor על ההנחה.",
        "למה בעצם?", "הסיכון הגדול הוא ההעברה ולא הממשק 🙂.", "בוא נבדוק בגוגל מה השער היום.", "הדוח אומר ש\"הנטישה\" ירדה ב־2.5 אחוז.",
    ]
    static let names = ["Dana", "Tom", "Maya", "Rafi", "Dana Levi", "דנה", "רפי", "Speaker 9"]
    static let facts = [
        "- The renewal was agreed on 3 March. [Gmail: Renewal]", "- Blue Harbor gets 10% off. [Slack: #sales]", "- The budget is 40,000. [Drive: Budget [EXT] 2026]",
        "- שער הדולר הוא 3.61. [boi.org.il]", "- Kubernetes 1.36 came out in April. [kubernetes.io]", "The renewal was agreed on 3 March.", "• Dana leads the project. [Calendar: Kickoff]",
        "- The renewal was agreed on 3 March. [Re: Gmail: Renewal, 4 Mar]", "- Rafi runs support since May. [Past call: Weekly]", "- It ends in March. [2]", "- 4,200 a year. [1]",
    ]
    static let documents = [
        "# Renewal\nThe renewal costs 4,200 a year. It ends on the third of March.\n\n# Discount\nBlue Harbor gets ten percent off the price of the import.\n\n# Launch\nThe launch is on Thursday, after the security review.",
        "הצעת מחיר\n\nהחידוש עולה 4,200 לשנה.\n\nהייבוא של ההזמנות הישנות לוקח שבועיים.\n\nרפי אחראי על התמיכה.",
        "name,role\nDana,lead\nRafi,support\nMaya,design",
        String(repeating: "Our support answers within two hours on weekdays. Kubernetes runs in three regions, and the migration takes nine weeks. ", count: 40),
    ]
}
