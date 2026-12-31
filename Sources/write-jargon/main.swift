import BaruchBlood
import BaruchNotes
import Foundation

// Writes the tech words of a saved transcript in Latin letters, with the code that a call runs, to measure it (Tests/bench/podcasts.py).
// usage: write-jargon [--ai] transcript.txt   ->  prints the same lines with their tech words
// A line can begin with the times that `transcribe-file --times` writes, and then a tab. One without Hebrew letters counts as English. A first line
// that begins with "# " stays.
// With --ai the lines also go to Claude Code, a few at a time as in a call. That uses your Claude plan.

func fail(_ words: String) -> Never {
    FileHandle.standardError.write(Data("\(words)\n".utf8))
    exit(1)
}

var arguments = Array(CommandLine.arguments.dropFirst())
let asks = arguments.first == "--ai"
if asks { arguments.removeFirst() }
guard arguments.count == 1 else { fail("usage: write-jargon [--ai] transcript.txt") }
guard let jargon = BloodJargon.make() else { fail("The core failed.") }
do {
    let rows = try String(contentsOfFile: arguments[0], encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    var starts: [String] = [], lines: [BloodJargonCheck.Line] = []
    for (i, row) in rows.enumerated() {
        let text = i == 0 && row.hasPrefix("# ") ? "" : row.split(separator: "\t", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        let isHebrew = text.contains(/[א-ת]/)
        starts.append(String(row.dropLast(text.count)))
        lines.append(.init(text: isHebrew ? jargon.written(text) : text, isHebrew: isHebrew, isDone: text.isEmpty))
    }
    if asks {
        let assistant = try await ClaudeCLI.find()
        // As if they were said one after the other. The replies come before the next lines here, so later requests have what they put right.
        for said in 1...lines.count + 1 {
            let isOver = said > lines.count, soFar = Array(lines.prefix(said))
            while let next = BloodJargonCheck.next(soFar.indices.map { lines[$0] }, isOver: isOver) {
                for i in next.passed + next.new { lines[i].isDone = true }
                guard let request = JargonRequest(before: next.before.map { lines[$0].text }.filter { !$0.isEmpty }, new: next.new.map { lines[$0] }) else { break }
                let texts = try await request.ask(assistant)
                for (i, text) in zip(next.new, texts) { if let text { lines[i].text = text } }
            }
        }
        assistant.stopWaiting()
    }
    print(zip(starts, lines).map { $0 + $1.text }.joined(separator: "\n"), terminator: "")
} catch { fail(error.localizedDescription) }
