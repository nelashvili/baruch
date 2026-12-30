import BaruchKit
import Foundation

// `list` says how many scripts there are. A number runs one of them, and prints it. From 1000 on it is one made up by chance.
let wanted = CommandLine.arguments.dropFirst().first ?? "list"
if wanted == "list" { print(scripts.count); exit(0) }
let number = Int(wanted)!
let (name, files, run) = number < 1000 ? scripts[number] : { ("random \(number)", $0.0, $0.1) }(randomScript(number))
Case.current = Case(name, files: files)
run(Case.current)
print(Case.current.line(files: files))
try? FileManager.default.removeItem(at: Case.current.folder)
exit(0)
