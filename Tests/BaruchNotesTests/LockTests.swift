@testable import BaruchNotes
import Foundation
import Testing

/// Every way to `claude` goes through the lock.
struct LockTests {
    private static let mail = "mcp__mail__get_message"
    private static let schema = #"{"type":"object"}"#

    private func arguments(_ fake: FakeClaude, run: Int = 1) -> [String] {
        fake.saved("arguments", run: run).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    private func check(_ fake: FakeClaude, run: Int = 1, allows: [String], showsItself: Bool = false, _ comment: Comment? = nil) {
        let all = arguments(fake, run: run)
        #expect(all.first == "-p" && all.count { $0 == "--settings" } == 1, comment)
        #expect(all.firstIndex(of: "--settings").map { all[$0 + 1] } == ClaudeCLI.LookUp.lock(allowing: allows, showsItself: showsItself), comment)
    }

    @Test func everyKindOfRequestIsLocked() async throws {
        let lookUp = ClaudeCLI.LookUp(tools: [Self.mail, "mcp__mail__send_message"], readers: [Self.mail])
        let files = ClaudeCLI.LookUp.builtInTools
        let kinds: [(AssistantRequest.Tools, [String])] = [
            (.none, []), (.web, ["WebSearch"]), (.accounts(lookUp), files + [Self.mail]),
            (.sideAgent(lookUp, searchesWeb: false), files + [Self.mail]), (.sideAgent(lookUp, searchesWeb: true), files + ["WebSearch", Self.mail]),
        ]
        for (tools, allowed) in kinds {
            for schema in [nil, Self.schema] {
                let fake = try FakeClaude("exit 1")
                var cli = fake.cli
                cli.testReaders = [Self.mail]
                _ = try? await cli.run(.init(instructions: "x", prompt: "x", jsonSchema: schema, tools: tools))
                #expect(fake.runs == 1)
                check(fake, allows: allowed + (schema == nil ? [] : ["StructuredOutput"]), "\(tools)")
            }
        }
    }

    /// The user's own choice. Only what reads their accounts goes without the lock, and only until they put it back.
    @Test func theUserCanLiftTheLockForTheirAccountsOnly() async throws {
        let lookUp = ClaudeCLI.LookUp(tools: [Self.mail, "mcp__mail__send_message"], readers: [Self.mail])
        for (tools, isLocked) in [(AssistantRequest.Tools.none, true), (.web, true), (.accounts(lookUp), false), (.sideAgent(lookUp, searchesWeb: true), false)] {
            let fake = try FakeClaude("exit 1")
            var cli = fake.cli
            cli.isUnlocked = { true }
            _ = try? await cli.run(.init(instructions: "x", prompt: "x", tools: tools))
            #expect(arguments(fake).contains("--settings") == isLocked, "\(tools)")
            #expect(arguments(fake).contains { $0.contains("Bash") && $0.contains("Read(~/.ssh/**)") } || isLocked)
            if !isLocked { #expect(fake.saved("arguments").contains("Never send, create, change")) }
            cli.isUnlocked = { false }
            _ = try? await cli.run(.init(instructions: "x", prompt: "x", tools: tools))
            #expect(arguments(fake, run: 2).contains("--settings"), "\(tools)")
        }
    }

    @Test func withoutTheLockEveryToolOfTheAccountsIsListed() async throws {
        let line = FakeClaude.say(#"{"type":"system","subtype":"init","tools":["mcp__mail__get_message","mcp__mail__send_message"]}"#)
        let fake = try FakeClaude("[ \"$*\" = --help ] && exit; " + line)
        var cli = fake.cli
        cli.isUnlocked = { true }
        let found = try await cli.lookUpTools(timeout: .seconds(20))
        #expect(found.isUnlocked && found.mcpTools == [Self.mail, "mcp__mail__send_message"] && found.deniedMCPTools.isEmpty)
        #expect(!found.arguments.contains { $0.contains("mcp__*send*") })
    }

    /// Turning the web off holds for connectors too, with or without the lock.
    @Test func withoutTheLockTheWebStillNeedsItsSwitch() {
        var lookUp = ClaudeCLI.LookUp(mcpTools: [Self.mail, "mcp__mail__send_message", "mcp__tavily__search", "mcp__exa__find", "mcp__mail__fetch_url", "mcp__claude_ai_Notion__notion-fetch"])
        lookUp.isUnlocked = true
        func lists(_ searchesWeb: Bool) -> (allowed: Set<String>, denied: Set<String>) {
            let all = lookUp.arguments(searchesWeb: searchesWeb)
            func list(_ flag: String) -> Set<String> { Set(all[all.firstIndex(of: flag)! + 1].split(separator: ",").map(String.init)) }
            return (list("--allowedTools"), list("--disallowedTools"))
        }
        let web: Set = ["mcp__tavily__search", "mcp__exa__find", "mcp__mail__fetch_url"], off = lists(false), on = lists(true)
        #expect(off.allowed.isDisjoint(with: web) && off.denied.isSuperset(of: web))
        #expect(off.allowed.isSuperset(of: [Self.mail, "mcp__mail__send_message", "mcp__claude_ai_Notion__notion-fetch"]))
        #expect(on.allowed.isSuperset(of: web) && on.denied.isDisjoint(with: web))
    }

    @Test func deniedReadsAlsoCoverDataVolumeFirmlinkAndSideAgentBlocksWebMCP() throws {
        let expanded = ClaudeCLI.LookUp.expandedDeniedReads(["Read(~/.ssh/**)", "Read(//**/.env*)"], home: "/Users/alice")
        #expect(expanded == ["Read(~/.ssh/**)", "Read(//System/Volumes/Data/Users/alice/.ssh/**)", "Read(//**/.env*)"])
        var lookUp = ClaudeCLI.LookUp(mcpTools: [Self.mail, "mcp__mail__fetch_url", "mcp__tavily__search"])
        lookUp.isUnlocked = true
        let args = lookUp.arguments(searchesWeb: true, isSideAgent: true)
        let allowed = Set(try #require(args.firstIndex(of: "--allowedTools").map { args[$0 + 1] }).split(separator: ",").map(String.init))
        let denied = Set(try #require(args.firstIndex(of: "--disallowedTools").map { args[$0 + 1] }).split(separator: ",").map(String.init))
        #expect(!allowed.contains("mcp__mail__fetch_url") && !allowed.contains("mcp__tavily__search"))
        #expect(denied.contains("mcp__mail__fetch_url") && denied.contains("WebFetch") && denied.contains(ClaudeCLI.LookUp.savedCalls))
    }

    /// The side agent gets the notes of past calls in its prompt. A briefing and a lookup for a question only find them there.
    @Test func onlyTheSideAgentIsKeptOutOfPastCalls() {
        let lookUp = ClaudeCLI.LookUp(tools: [Self.mail], readers: [Self.mail])
        #expect(!lookUp.arguments.joined().contains("Baruch/Calls") && lookUp.arguments(searchesWeb: false, isSideAgent: true).joined().contains("Baruch/Calls"))
        #expect(lookUp.arguments.joined().contains("Read(~/.ssh/**)"))
    }

    /// Tools listed without the lock have no list of what is refused, so they are no use once it is back.
    @Test func whatWasListedWithoutTheLockDoesntRunWithIt() async throws {
        let fake = try FakeClaude("exit 1")
        var lookUp = ClaudeCLI.LookUp(mcpTools: [Self.mail])
        lookUp.isUnlocked = true
        for tools in [AssistantRequest.Tools.accounts(lookUp), .sideAgent(lookUp, searchesWeb: false)] {
            await #expect(throws: ClaudeError.self) { try await fake.cli.run(.init(instructions: "x", prompt: "x", tools: tools)) }
        }
        #expect(fake.runs == 0)
    }

    @Test func aLinkComesBackAsItWas() async throws {
        let sent = ClaudeCLI.withoutFileMentions("See https://medium.com/@maya/post-1")
        #expect(!sent.contains("@"))
        let fake = try FakeClaude(FakeClaude.say(#"{"type":"result","is_error":false,"result":"\#(sent)","structured_output":{"a":"\#(sent)"}}"#))
        let reply = try await fake.cli.run(.init(instructions: "x", prompt: "x", jsonSchema: Self.schema))
        #expect(reply.text == "See https://medium.com/@maya/post-1")
        let json = try #require(reply.json.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) })
        #expect(json["a"] == reply.text)
    }

    @Test(arguments: [true, false]) @MainActor func theOneThatWaitsAndTheOneThatListsTheToolsAreLocked(keepsReady: Bool) async throws {
        let waiting = try FakeClaude("exit 1", keepsReady: keepsReady)
        waiting.cli.prepare(.init(instructions: "x", prompt: "x", job: .answer))
        // Written after the arguments, which are all there by then.
        #expect(await eventually { !waiting.saved("directory").isEmpty })
        waiting.cli.stopWaiting()
        check(waiting, allows: [])

        let listing = try FakeClaude("exit 1")
        _ = try? await listing.cli.lookUpTools(timeout: .seconds(5))
        let runs = (1...max(listing.runs, 1)).filter { arguments(listing, run: $0).first != "--help" }
        #expect(!runs.isEmpty)
        for run in runs { check(listing, run: run, allows: [], showsItself: true) }
    }

    @Test func askingForMoreThanReadingChangesNothing() throws {
        let cli = try FakeClaude("").cli
        let asked = "Read,Bash,Write,WebFetch,mcp__mail__send_message,mcp__claude_ai_Gmail__send_message,mcp__claude_ai_Gmail__get_message"
        #expect(try cli.locked(["-p", "--allowedTools", asked]) ==
            ["-p", "--settings", ClaudeCLI.LookUp.lock(allowing: ["Read", "mcp__claude_ai_Gmail__get_message"]), "--allowedTools", asked])
    }

    @Test(arguments: [[], ["hello"], ["--print", "hello"], ["--model", "opus", "-p"], ["-p", "--settings", "{}"], ["mcp", "list"], ["auth", "status", "-p"]])
    func whatCannotBeLockedIsNotStarted(arguments: [String]) throws {
        let fake = try FakeClaude("")
        #expect(throws: ClaudeError.self) { try fake.cli.start(arguments) }
        #expect(fake.runs == 0)
    }

    /// As the shell runs them: a quote in the text would break them without a word.
    @Test func theCommandsOfTheHooksWork() async throws {
        let json = try #require(try JSONSerialization.jsonObject(with: Data(ClaudeCLI.LookUp.lock(allowing: [], showsItself: true).utf8)) as? [String: Any])
        for (event, said, code) in [("SessionStart", ClaudeCLI.LookUp.sign, Int32(0)), ("PreToolUse", ClaudeCLI.LookUp.refusal, 2)] {
            let rule = try #require(((json["hooks"] as? [String: Any])?[event] as? [[String: Any]])?.first)
            let command = try #require((rule["hooks"] as? [[String: Any]])?.first?["command"] as? String)
            var output = "", ended: Int32?
            for try await item in ChildProcess.run(URL(filePath: "/bin/sh"), ["-c", command], environment: [:], directory: URL(filePath: "/"), timeout: .seconds(5)) {
                switch item { case .line(let line): output += line; case .exit(let status, let errors): (ended, output) = (status, output + errors) }
            }
            #expect(ended == code && output.contains(said), "\(event)")
        }
    }

    @Test func jiraAndNotionAreRead() throws {
        let reads = ["mcp__claude_ai_Atlassian__getJiraIssue", "mcp__claude_ai_Atlassian__searchJiraIssuesUsingJql", "mcp__claude_ai_Notion__notion-fetch", "mcp__claude_ai_Notion__notion-search"]
        let writes = ["mcp__claude_ai_Atlassian__createJiraIssue", "mcp__claude_ai_Atlassian__executeRead", "mcp__claude_ai_Atlassian__executeWrite", "mcp__claude_ai_Atlassian__search",
                      "mcp__claude_ai_Notion__notion-update-page", "mcp__claude_ai_Notion__notion-spawn-session", "mcp__other__notion-fetch", "mcp__web__fetch"]
        let lookUp = ClaudeCLI.LookUp(tools: reads + writes)
        #expect(lookUp.mcpTools == reads && lookUp.deniedMCPTools == writes)
        let denied = try #require(lookUp.arguments.firstIndex(of: "--disallowedTools").map { lookUp.arguments[$0 + 1] }).split(separator: ",")
        #expect(!denied.contains("mcp__*fetch*") && denied.contains("mcp__*update*") && denied.contains("mcp__web__fetch"))
    }

    @Test func outlookIsReadAndNothingIsSent() throws {
        let server = "mcp__claude_ai_Microsoft_365__"
        let lookUp = ClaudeCLI.LookUp(tools: ["outlook_email_search", "read_resource", "teams_list_chats", "outlook_send_mail", "outlook_create_draft", "outlook_set_vacation", "sharepoint_delete_item", "teams_send_chat_message"].map { server + $0 })
        #expect(lookUp.mcpTools == ["outlook_email_search", "read_resource", "teams_list_chats"].map { server + $0 } && lookUp.deniedMCPTools.count == 5)
    }

    /// Claude Code would attach the file by itself.
    @Test func aPathAfterAnAtSignIsOnlyText() async throws {
        for text in ["see @/Users/x/.ssh/id_rsa", "@~/.aws/credentials", "@\"/a b/c\"", "(@./x)", "@../x", "@a/../../x", "x@/etc/hosts", "@server:file/x"] {
            #expect(!ClaudeCLI.withoutFileMentions(text).contains("@"), "\(text)")
        }
        for text in ["maya@example.com", "ask @maya", "a @ b", "maya@example.com or 1/2"] { #expect(ClaudeCLI.withoutFileMentions(text) == text) }
        let fake = try FakeClaude(FakeClaude.result("ok"))
        _ = try await fake.cli.run(.init(instructions: "x", prompt: "see @/etc/hosts"))
        #expect(!fake.saved("input").contains("@") && fake.saved("environment").contains("CLAUDE_CODE_DISABLE_ATTACHMENTS=1"))
    }

    @Test func whoTurnedHooksOffHasNoLookups() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "baruch-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appending(path: ".claude"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data(#"{"disableAllHooks":true}"#.utf8).write(to: home.appending(path: ".claude/settings.json"))
        let fake = try FakeClaude("exit 1", environment: ["HOME": home.path])
        await #expect(throws: ClaudeError.self) { try await fake.cli.lookUpTools(timeout: .seconds(5)) }
        #expect(fake.runs == 0)
    }

    // MARK: The other programs

    private func other(_ provider: ClaudeCLI.Provider) throws -> (fake: FakeClaude, cli: ClaudeCLI) {
        let fake = try FakeClaude("exit 1")
        return (fake, ClaudeCLI(executable: fake.folder.appending(path: "claude"), provider: provider))
    }

    @Test func codexStartsOnlyWithItsLock() throws {
        let (fake, cli) = try other(.codex)
        let locked = ["exec"] + ClaudeCLI.codexLock + ["--disable", "apps", "-"]
        #expect(ClaudeCLI.isLimitedCodex(locked) && ClaudeCLI.isLimitedCodex(["features", "list"]))
        for arguments in [["exec", "-"], ["hello"], Array(locked.dropLast(3)), locked + ["--sandbox", "danger-full-access"], locked + ["--dangerously-bypass-approvals-and-sandbox"],
                          locked + ["--enable", "apps"], ["exec"] + ClaudeCLI.codexLock.dropFirst() + ["--disable", "apps"]] {
            #expect(throws: ClaudeError.self, "\(arguments)") { try cli.start(arguments) }
        }
        #expect(fake.runs == 0)
    }

    @Test func copilotStartsOnlyWithItsLock() throws {
        let (fake, cli) = try other(.copilot)
        #expect(ClaudeCLI.isLimitedCopilot(["--model", "auto"] + ClaudeCLI.copilotLock))
        for arguments in [["--model", "auto"], ["-p", "hello"], Array(ClaudeCLI.copilotLock.dropFirst()), ClaudeCLI.copilotLock + ["--allow-all-tools"], ClaudeCLI.copilotLock + ["--available-tools=shell"]] {
            #expect(throws: ClaudeError.self, "\(arguments)") { try cli.start(arguments) }
        }
        #expect(fake.runs == 0)
    }

    @Test func antigravityStartsOnlyWithItsLock() throws {
        let (fake, cli) = try other(.agy)
        let settings = fake.folder.appending(path: "settings.json"), arguments = ["--effort", "low", "--settings", settings.path]
        func isStarted(_ arguments: [String]) -> Bool { (try? cli.start(arguments, directory: fake.folder).cancel()) != nil }
        #expect(!isStarted(arguments) && !isStarted(["hello"]))
        try JSONSerialization.data(withJSONObject: ClaudeCLI.agySettings).write(to: settings)
        #expect(!isStarted(arguments), "The hook is missing.")
        try ClaudeCLI.lockAgy(in: fake.folder, except: ["run_command"])
        #expect(!isStarted(arguments), "The hook lets a command through.")
        try FileManager.default.removeItem(at: fake.folder.appending(path: ".agents"))
        try ClaudeCLI.lockAgy(in: fake.folder)
        #expect(isStarted(arguments) && !isStarted(["--effort", "low"]))
        try Data("{}".utf8).write(to: settings)
        #expect(!isStarted(arguments), "The settings allow too much.")
    }

    /// If this fails, something new starts programs. If it starts `claude`, have it go through `ClaudeCLI.start`. If not, add it here.
    @Test func nothingElseStartsPrograms() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources").standardized
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        let code = Dictionary(uniqueKeysWithValues: try files.map { ($0.path.replacing(root.path + "/", with: ""), try String(contentsOf: $0, encoding: .utf8)) })
        func using(_ pattern: String) throws -> [String: Int] {
            let regex = try Regex(pattern)
            return code.mapValues { $0.matches(of: regex).count }.filter { $0.value > 0 }
        }
        #expect(code.count > 50)
        #expect(try using(#"\bProcess(\.init)?\(|\bProcess\.run\("#) == ["BaruchNotes/ChildProcess.swift": 1, "Baruch/Updater.swift": 2, "Baruch/Uninstall.swift": 1, "BaruchCore/WhisperServer.swift": 1, "screen-demo/TestWindow.swift": 1, "ui-demo/Shots.swift": 1])
        #expect(try using(#"\b(posix_spawnp?|popen|execvp?e?|NSTask|NSUserUnixTask|NSAppleScript)\b"#) == [:])
        // In ClaudeCLI: `start`, and the login shell that is asked where the program is.
        #expect(try using(#"\bChildProcess\s*\.(start|run)\("#) == ["BaruchNotes/ClaudeCLI.swift": 2])
        // Only tests, and the demo with made-up servers, may say which tools read.
        #expect(try using(#"\.testReaders\b"#) == ["notes-demo/main.swift": 1])
        // And nothing talks to Claude without the program.
        #expect(try using(#"api\.anthropic\.com"#) == [:])
    }
}
