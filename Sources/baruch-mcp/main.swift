import BaruchCalls
import BaruchKit
import Foundation

// Baruch's saved calls for AI agents on this Mac. The agent starts it and talks to it over stdin and stdout; it ends when that closes.
// It is in Baruch.app, whose setting says whether private calls are open. For tests, --folder <path> has other calls than the user's.
let arguments = CommandLine.arguments
let folder: URL
switch arguments.count {
case 1: folder = FolderStore.defaultFolder.deletingLastPathComponent()
case 3 where arguments[1] == "--folder": folder = URL(filePath: arguments[2], directoryHint: .isDirectory)
default:
    FileHandle.standardError.write(Data("usage: baruch-mcp [--folder <path>]\n".utf8))
    exit(2)
}
let server = CallsServer(reader: CallReader(folder: folder) { AgentAccess.readsPrivateCalls(of: Bundle.main.bundleIdentifier) },
                         version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
                         isOwnRun: CallsServer.isOwnRun(ProcessInfo.processInfo.environment))
while let line = readLine() {
    guard line.contains(where: { !$0.isWhitespace }) else { continue }
    autoreleasepool {
        if let answer = server.answer(line) { FileHandle.standardOutput.write(Data((answer + "\n").utf8)) }
    }
}
