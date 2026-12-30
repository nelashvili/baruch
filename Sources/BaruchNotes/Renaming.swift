import BaruchBlood

/// A speaker's new name, put in place of the old one in text that was already written, such as notes. The rules are in renaming.blood.
public struct Renaming: Equatable, Sendable {
    public var was, name: String
    let others: [String]

    /// `others` are the names of everyone else on the call.
    public init(was: String, name: String, others: some Sequence<String> = []) {
        var seen: Set<String> = []
        (self.was, self.name, self.others) = (was, name, others.filter { seen.insert($0).inserted })
    }

    /// Whole names in the same case: "Will" is a name and "will" isn't. Longer names the old one is part of are someone else's and stay.
    public func applied(to text: String) -> String {
        CoreFunction.rename.ask(room: 2 * text.utf8.count + 64) {
            $0.put(was)
            $0.put(name)
            $0.put(others)
            $0.put(text)
        } read: { try $0.text() } orSwift: { RenamingInSwift(self).applied(to: text) }
    }
}
