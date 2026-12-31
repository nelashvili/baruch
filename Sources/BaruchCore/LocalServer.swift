import Foundation

/// A program with a model that is asked over HTTP by this app only. It listens on this Mac alone, and ends when Baruch does, however that is.
final class LocalServer: Sendable {
    let endpoint: URL
    private let process: Process
    private let lifeline: Pipe

    /// `arguments` gets the port. `environment` nil passes on the app's own. `isKilled` ends it at once, with no time to put anything in order.
    init(binary: String, environment: [String: String]? = nil, isKilled: Bool = false, port: UInt16, arguments: [String]) throws {
        endpoint = URL(string: "http://127.0.0.1:\(port)")!
        process = Process()
        lifeline = Pipe()
        // The shell ends the server when our end of the pipe closes, even if the app crashes, and ends itself when the
        // server does, which is how `isRunning` notices.
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "exec 3<&0; \"$@\" 3<&- & server=$!; { read _ <&3; kill \(isKilled ? "-KILL " : "")$server; } & wait $server; kill $!", "sh", binary] + arguments
        if let environment { process.environment = environment }
        // Another program the app starts must not keep the pipe open.
        _ = fcntl(lifeline.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        process.standardInput = lifeline
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    /// Until the server is gone, not only told to go: the shell waits for it.
    var isRunning: Bool { process.isRunning }
    func stop() { try? lifeline.fileHandleForWriting.close() }

    /// Asks `path` until it answers. False if the server ended or that took too long.
    func isReady(at path: String = "", within limit: Duration, asking session: URLSession = .shared) async throws -> Bool {
        let deadline = ContinuousClock.now + limit, url = path.isEmpty ? endpoint : endpoint.appending(path: path)
        while process.isRunning, ContinuousClock.now < deadline {
            if let (_, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 { return true }
            try await Task.sleep(for: .milliseconds(200))
        }
        return false
    }

    /// Nil if there is none.
    static func freePort() -> UInt16? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, length) == 0 && getsockname(fd, $0, &length) == 0
            }
        }
        return ok ? UInt16(bigEndian: address.sin_port) : nil
    }
}
