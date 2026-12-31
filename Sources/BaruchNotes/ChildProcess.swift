import Foundation
import Synchronization

/// Runs a program and streams its output lines. Ending or cancelling the stream kills the program.
enum ChildProcess {
    /// A program that has started and waits for its input, so the time it takes to start isn't spent later.
    final class Waiting: Sendable {
        let output: AsyncThrowingStream<Output, any Error>
        private let begin: @Sendable (Data, Duration) -> Void
        private let stop: @Sendable () -> Void
        private let running: @Sendable () -> Bool
        private let ended: @Sendable (@escaping @Sendable () -> Void) -> Void

        fileprivate init(output: AsyncThrowingStream<Output, any Error>, begin: @escaping @Sendable (Data, Duration) -> Void,
                         stop: @escaping @Sendable () -> Void, running: @escaping @Sendable () -> Bool,
                         ended: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void) {
            (self.output, self.begin, self.stop, self.running, self.ended) = (output, begin, stop, running, ended)
        }

        var isRunning: Bool { running() }
        /// Gives the program its input. The time limit counts from here.
        func send(_ input: Data, timeout: Duration) { begin(input, timeout) }
        func cancel() { stop() }
        /// Once the program has ended, for whatever reason.
        func whenEnded(_ work: @escaping @Sendable () -> Void) { ended(work) }
    }
    enum Output: Sendable {
        case line(String)
        case exit(code: Int32, errorText: String)
    }
    struct TimedOut: Error {}

    static func run(
        _ executable: URL, _ arguments: [String], environment: [String: String],
        directory: URL, input: Data = Data(), timeout: Duration
    ) -> AsyncThrowingStream<Output, any Error> {
        do {
            let waiting = try start(executable, arguments, environment: environment, directory: directory)
            waiting.send(input, timeout: timeout)
            return waiting.output
        } catch { return AsyncThrowingStream { $0.finish(throwing: error) } }
    }

    static func start(
        _ executable: URL, _ arguments: [String], environment: [String: String], directory: URL
    ) throws -> Waiting {
        // Of a private call no program is started any more. Some get their words on the command line.
        if let gate = AssistantGate.current, gate.isClosed { throw AssistantGate.closed }
        let (output, continuation) = AsyncThrowingStream.makeStream(of: Output.self)
        let process = Process()
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        let finished = DispatchGroup()
        finished.enter()
        // Apart from `finished`, which also waits for whatever the program started and left behind with its output.
        let exited = DispatchGroup()
        exited.enter()
        process.terminationHandler = { _ in
            exited.leave()
            finished.leave()
        }
        do { try process.run() } catch {
            exited.leave()
            finished.leave()
            throw error
        }

        let timer = DispatchWorkItem { continuation.finish(throwing: TimedOut()) }
        let running = Running(process: process, timer: timer)
        continuation.onTermination = { _ in
            running.stop()
        }

        let writer = stdin.fileHandleForWriting
        #if os(macOS)
        // Without this, a program that exits before reading its input would take the whole app down with SIGPIPE.
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        #endif
        let begin: @Sendable (Data, Duration) -> Void = { input, timeout in
            let gate = AssistantGate.current  // Of the request, which may not be the one that started the program.
            running.shared.gate.withLock { $0 = gate }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout.seconds, execute: running.timer)
            DispatchQueue.global().async {
                // The call may have been made private, or the request given up, while this was queued.
                guard gate?.isClosed != true, !running.shared.isStopped.withLock({ $0 }) else { return running.stop() }
                try? writer.write(contentsOf: input)
                try? writer.close()
            }
        }

        // Each reader waits as long as the program runs. The global queue has 64 threads for all of Baruch: with enough programs that wait, none
        // would be left to send a request or to end one. Queues of their own get threads beyond those.
        let errors = ErrorText()
        let errorReader = stderr.fileHandleForReading
        DispatchQueue(label: "errors of a program").async(group: finished) {
            errors.data = (try? errorReader.readToEnd()) ?? Data()
        }
        let reader = stdout.fileHandleForReading
        DispatchQueue(label: "output of a program").async(group: finished) {
            var buffer = Data()
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let end = buffer.firstIndex(of: 0x0A) {
                    continuation.yield(.line(String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)))
                    buffer = Data(buffer[(end + 1)...])
                }
            }
            if !buffer.isEmpty { continuation.yield(.line(String(decoding: buffer, as: UTF8.self))) }
        }
        finished.notify(queue: .global()) {
            continuation.yield(.exit(code: running.process.terminationStatus,
                                     errorText: String(decoding: errors.data, as: UTF8.self)))
            continuation.finish()
        }
        return Waiting(output: output, begin: begin, stop: { continuation.finish(throwing: CancellationError()) },
                       running: { running.process.isRunning }, ended: { exited.notify(queue: .global(), execute: $0) })
    }

    /// Neither type is Sendable, but cancelling, signalling and reading the status are safe from any thread.
    private struct Running: @unchecked Sendable {
        let process: Process
        let timer: DispatchWorkItem
        let shared = Shared()
        final class Shared: Sendable {
            let isStopped = Mutex(false)
            let gate = Mutex<AssistantGate?>(nil)
        }

        func stop() {
            timer.cancel()
            shared.isStopped.withLock { $0 = true }
            guard process.isRunning else { return }
            // A program that looks something up asks again and again. Of a private call it must not ask once more while it ends.
            let isPrivate = shared.gate.withLock { $0?.isClosed == true }
            if !isPrivate { process.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + (isPrivate ? 0 : 1)) {
                guard process.isRunning else { return }
                #if os(macOS)
                // `copilot` is a launcher, and what it started would live on without it.
                var children = [pid_t](repeating: 0, count: 64)
                let count = proc_listchildpids(process.processIdentifier, &children, Int32(children.count * MemoryLayout<pid_t>.stride))
                for child in children.prefix(max(0, Int(count))) where child > 0 { Darwin.kill(child, SIGKILL) }
                Darwin.kill(process.processIdentifier, SIGKILL)
                #else
                process.terminate()
                #endif
            }
        }
    }

    /// Written by one thread, then read after the dispatch group says that thread is done.
    private final class ErrorText: @unchecked Sendable { var data = Data() }
}

extension Duration {
    public var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
