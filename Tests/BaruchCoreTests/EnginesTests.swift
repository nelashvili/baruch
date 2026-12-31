import Foundation
import Synchronization
import Testing
@testable import BaruchCore

@Suite(.serialized) struct EnginesTests {
    private let folder = URL.temporaryDirectory.appending(path: "engines test \(UUID().uuidString)")

    private func program(_ name: String, _ script: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @Test func defaultsAreBaruchsFolderAndHomebrew() {
        #expect(HebrewModel.fileURL == URL.applicationSupportDirectory.appending(path: "Baruch/ggml-ivrit-turbo.bin"))
        #expect(HebrewModel.serverBinary.map { ["/opt/homebrew/bin/whisper-server", "/usr/local/bin/whisper-server"].contains($0) } ?? true)
    }

    @Test func aHostsFolderAndServerAreTheOnlyOnesUsed() throws {
        defer { Engines.files = .init(); try? FileManager.default.removeItem(at: folder) }
        let server = try program("whisper-server", "exit 0")
        Engines.configure(modelFolder: folder, whisperServer: server)
        #expect(HebrewModel.serverBinary == server.path)
        #expect(!HebrewModel.isReady)
        try Data().write(to: folder.appending(path: "ggml-ivrit-turbo.bin"))
        #expect(HebrewModel.isReady)

        // Homebrew's must not step in for the app's own that is missing.
        Engines.configure(modelFolder: folder, whisperServer: folder.appending(path: "missing"))
        #expect(!HebrewModel.hasWhisper)
    }

    /// In a task that was cancelled because a call starts, the model for the notes isn't started any more. One that runs is gone at once, also if
    /// it doesn't end when asked to.
    @Test func aCancelledRequestStartsNoModel() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-llama-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let binary = folder.appending(path: "llama-server"), model = folder.appending(path: "model"), started = folder.appending(path: "started")
        try Data("#!/bin/sh\ntrap '' TERM\necho $$ > '\(started.path)'\nexec sleep 60\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        try Data().write(to: model)
        let server = LlamaServer(binary: binary.path, model: model)
        func ask() -> Task<Data, any Error> { Task { try await server.ask(instructions: "", prompt: "", schema: "{}", within: .seconds(60)) } }
        func askTooLate(_ server: LlamaServer) async -> any Error {
            await Task {
                withUnsafeCurrentTask { $0?.cancel() }
                do { _ = try await server.ask(instructions: "", prompt: "", schema: "{}", within: .seconds(60)); return URLError(.unknown) } catch { return error }
            }.value
        }
        // Without a program, whoever tries to start it says so. This one never gets that far.
        #expect(await askTooLate(LlamaServer(binary: nil, model: model)) is CancellationError)
        #expect(await askTooLate(server) is CancellationError)
        try await Task.sleep(for: .milliseconds(300))
        #expect(!FileManager.default.fileExists(atPath: started.path))
        let late = ask()
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: started.path) { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(100))
        let id = try #require(pid_t(String(contentsOf: started, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        let start = ContinuousClock.now
        late.cancel()
        _ = await late.result
        #expect(kill(id, 0) != 0 && ContinuousClock.now - start < .seconds(3))
    }

    /// In a folder with spaces, and with another program started meanwhile that takes along every open file.
    @Test func theServerEndsWhenItIsStopped() async throws {
        defer { Engines.files = .init(); try? FileManager.default.removeItem(at: folder) }
        let pidFile = folder.appending(path: "pid")
        Engines.configure(modelFolder: folder, whisperServer: try program("whisper-server", """
            echo $$ > "${0%/*}/pid"
            while [ "$1" != --port ]; do shift; done
            cd "${0%/*}" && exec /usr/bin/python3 -m http.server --bind 127.0.0.1 "$2"
            """))
        let server = try await WhisperServer.start(language: "he", model: HebrewModel.fileURL)
        let pid = try #require(pid_t(String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .newlines)))

        var other = pid_t()
        var arguments = [strdup("/bin/sleep"), strdup("30"), nil]
        defer { arguments.forEach { free($0) }; kill(other, SIGKILL); waitpid(other, nil, 0) }
        #expect(posix_spawn(&other, "/bin/sleep", nil, nil, &arguments, nil) == 0)

        #expect(kill(pid, 0) == 0)
        server.stop()
        for _ in 0..<50 where kill(pid, 0) == 0 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(kill(pid, 0) != 0)
    }

    /// Also from another program, and the system lets go of it when that is killed.
    @Test func aLockEndsWithWhoeverHasIt() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "baruch-lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let one = try #require(FileLock(url, isShared: true)), two = FileLock(url, isShared: true)
            #expect(two != nil && FileLock(url) == nil)
            withExtendedLifetime((one, two)) {}
        }
        let other = Process(), output = Pipe()
        (other.executableURL, other.standardOutput) = (URL(filePath: "/usr/bin/python3"), output)
        other.arguments = ["-I", "-c", "import fcntl,sys,time; f=open(sys.argv[1],'w'); fcntl.flock(f,fcntl.LOCK_EX); print('has it',flush=True); time.sleep(60)", url.path]
        try other.run()
        #expect(!output.fileHandleForReading.availableData.isEmpty)
        #expect(FileLock(url) == nil && FileLock(url, isShared: true) == nil)
        kill(other.processIdentifier, SIGKILL)
        other.waitUntilExit()
        #expect(FileLock(url) != nil)
    }

    /// Closed twice, the number of the file may be that of another thread's by then.
    @Test func aLockClosesItsFileOnce() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "baruch-lock-\(UUID().uuidString)"), closed = Mutex(0)
        defer { try? FileManager.default.removeItem(at: url) }
        @Sendable func count(_ file: Int32) {
            closed.withLock { $0 += 1 }
            close(file)
        }
        var first = FileLock(url, closing: count)
        #expect(first != nil && closed.withLock { $0 } == 0)
        #expect(FileLock(url, closing: count) == nil)
        #expect(closed.withLock { $0 } == 1)
        first = nil
        #expect(closed.withLock { $0 } == 2)
    }

    /// Only one that another has is a reason to wait.
    @Test func whereThereCanBeNoLockNobodyWaits() {
        let url = FileManager.default.temporaryDirectory.appending(path: "baruch-never-there-\(UUID().uuidString)/lock")
        #expect(FileLock(url) != nil && FileLock(url, isShared: true) != nil)
    }

    @Test func readsWhileAnotherThreadSets() async {
        defer { Engines.files = .init() }
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<200 {
                group.addTask {
                    if i.isMultiple(of: 2) { Engines.configure(modelFolder: URL(filePath: "/a"), whisperServer: URL(filePath: "/a/server")) }
                    // Never one setting's folder with another's server.
                    let files = Engines.files
                    #expect((files.modelFolder.path == "/a") == (files.whisperServer != nil))
                }
            }
        }
    }

    @Test func aServerThatExitsAtOnceIsReportedAtOnce() async throws {
        defer { Engines.files = .init(); try? FileManager.default.removeItem(at: folder) }
        Engines.configure(modelFolder: folder, whisperServer: try program("whisper-server", "exit 1"))
        let start = ContinuousClock.now
        await #expect(throws: TranscriberError.self) { _ = try await WhisperServer.start(language: "he", model: HebrewModel.fileURL) }
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test func givingUpEndsAServerThatIsStillStarting() async throws {
        defer { Engines.files = .init(); try? FileManager.default.removeItem(at: folder) }
        let pidFile = folder.appending(path: "pid")
        Engines.configure(modelFolder: folder, whisperServer: try program("whisper-server", #"echo $$ > "${0%/*}/pid"; exec sleep 50"#))
        try Data().write(to: HebrewModel.fileURL)
        let engine = Task { try await TranscriptionEngine(choice: .hebrew) }
        var pid: pid_t?
        for _ in 0..<100 where pid == nil {
            try await Task.sleep(for: .milliseconds(50))
            pid = (try? String(contentsOf: pidFile, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .newlines)) }
        }
        let server = try #require(pid), start = ContinuousClock.now
        engine.cancel()
        await #expect(throws: (any Error).self) { _ = try await engine.value }
        for _ in 0..<50 where kill(server, 0) == 0 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(kill(server, 0) != 0)
        #expect(ContinuousClock.now - start < .seconds(10))
    }
}
