import BaruchKit
import Foundation

// `list` says how many scripts there are. A number runs one of them, and prints it. From 1000 on it is one made up by chance.
// `read <file>` has a saved call that the Blood core wrote in each line, and looks whether Swift reads all of it.
let wanted = CommandLine.arguments.dropFirst().first ?? "list"
if wanted == "list" { print(scripts.count); exit(0) }
if wanted == "read" {
    let all = try String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8).split(separator: "\n")
    let wrong = all.filter { line in
        guard let call = try? JSONDecoder().decode(SavedCall.self, from: Data(line.utf8)), let again = try? JSONEncoder().encode(call) else { return true }
        return try! JSONSerialization.jsonObject(with: again) as! NSDictionary != JSONSerialization.jsonObject(with: Data(line.utf8)) as! NSDictionary
    }
    print("\(all.count) calls, \(wrong.count) wrong")
    wrong.prefix(3).forEach { print($0) }
    exit(wrong.isEmpty ? 0 : 1)
}
let number = Int(wanted)!
let (name, files, run) = number < 1000 ? scripts[number] : { ("random \(number)", $0.0, $0.1) }(randomScript(number))
Case.current = Case(name, files: files)
run(Case.current)
print(Case.current.line(files: files))
try? FileManager.default.removeItem(at: Case.current.folder)
exit(0)
