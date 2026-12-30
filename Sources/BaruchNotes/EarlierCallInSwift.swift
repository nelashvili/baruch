/// How `EarlierCall` was described before that moved to Blood (saved_calls.blood). It answers when the core fails, and stays for one release.
extension EarlierCall {
    private static let length = 1_200

    func describedInSwift(at path: String?, time: String) -> String {
        func list(_ name: String, _ items: [String]) -> String? { items.isEmpty ? nil : "\(name): " + items.joined(separator: "; ") }
        func line(_ text: String?, _ length: Int) -> String? { text.map { String($0.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(length)) } }
        // The summary gets what the rest leaves, so that a long one doesn't cut off what was decided.
        let with = line(list("With", people), 200), decided = line(list("Decided", decisions), 400), open = line(list("Open", openItems), 300)
        let left = Self.length - [with, decided, open].reduce(0) { $0 + ($1?.count ?? 0) }
        let heading = line(title, 200) ?? ""
        return ["## \(time), \(heading)", with, line("Summary: " + summary, left), decided, open, path.map { "Transcript: \($0)" }].compactMap { $0 }.joined(separator: "\n")
    }
}
