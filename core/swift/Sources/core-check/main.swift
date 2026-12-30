import Foundation

// core-check fixtures <folder>    compares both languages with the recorded cases
// core-check random [count]       compares them with each other on made-up text and voices, and on every code point
// core-check clips [count]        compares where they cut made-up sound
// core-check live                 calls the other rules for a running call once each
// core-check trap                 forces a trap and goes on
// core-check flows                saves the lookups and the ready programs, forces a trap and goes on from what was saved
// core-check bench <folder>       times both, and prints JSON
// core-check memory <folder>      what 20,000 calls leave behind, in JSON
// core-check cold swift|blood     what the first call costs, in this process
let arguments = CommandLine.arguments
switch arguments.dropFirst().first {
case "fixtures" where arguments.count > 2: 
    let folder = URL(filePath: arguments[2])
    let results = [try checkFixtures(in: folder), try checkClipFixtures(in: folder)]
    exit(results.allSatisfy(\.self) ? 0 : 1)
case "random": exit(try checkRandom(count: arguments.count > 2 ? Int(arguments[2])! : 200_000) ? 0 : 1)
case "clips": exit(try checkRandomClips(count: arguments.count > 2 ? Int(arguments[2])! : 1000) ? 0 : 1)
case "live": exit(try checkLive() ? 0 : 1)
case "trap": exit(try checkTrap() ? 0 : 1)
case "flows": exit(try checkFlows() ? 0 : 1)
case "bench" where arguments.count > 2: try bench(with: URL(filePath: arguments[2]))
case "memory" where arguments.count > 2: try memory(with: URL(filePath: arguments[2]))
case "cold" where arguments.count > 2: try cold(arguments[2])
default: print("see main.swift for what to pass"); exit(2)
}
