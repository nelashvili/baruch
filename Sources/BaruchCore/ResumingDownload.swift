import CryptoKit
import Foundation

/// A large file that goes on where it stopped: after a dropped connection by itself, and after Baruch was closed the next time.
/// What is there so far waits in `partial`. The address must always give the same file.
struct ResumingDownload {
    let source: URL
    let partial: URL
    /// Between tries that brought nothing new. After the last one it gives up, and what is there stays for the next time.
    var waits: [Duration] = [.seconds(2), .seconds(5), .seconds(15), .seconds(30), .seconds(60)]
    var configuration = URLSessionConfiguration.ephemeral

    struct Refused: Error { let status: Int }

    func run(progress: @escaping @Sendable (Double) -> Void) async throws {
        var failures = 0
        while true {
            let before = size
            do { return try await receive(from: before, progress: progress) } catch {
                try Task.checkCancellation()
                guard Self.mayPass(error) else { throw error }
                failures = size > before ? 0 : failures + 1
                guard failures <= waits.count else { throw error }
                try await Task.sleep(for: waits[max(0, failures - 1)])
            }
        }
    }

    /// Downloads it, or the rest of it, and puts it in place only if it is the right file.
    func fetch(to file: URL, sha256: String, refused: String, damaged: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        do { try await run(progress: progress) } catch let error as Refused { throw TranscriberError(.modelNotDownloaded, refused, mayPass: Self.mayPass(error)) }
        let isRight = try Self.checksum(of: partial) == sha256
        try Task.checkCancellation()  // What is there stays, and is only checked the next time.
        guard isRight else {
            try? FileManager.default.removeItem(at: partial)  // Going on from it would never help.
            throw TranscriberError(.modelDamaged, damaged)
        }
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: partial, to: file)
    }

    /// Takes seconds for a large file, and ends when the download is cancelled.
    static func checksum(of url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let data = try file.read(upToCount: 8 << 20), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    var size: Int64 { (try? FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? Int64) ?? 0 }

    /// Not a full disk, or a file that isn't there any more.
    static func mayPass(_ error: any Error) -> Bool {
        if let refused = error as? Refused { return refused.status >= 500 || [408, 429].contains(refused.status) }
        return error is URLError || (error as? TranscriberError)?.mayPass == true
    }

    private func receive(from start: Int64, progress: @escaping @Sendable (Double) -> Void) async throws {
        var request = URLRequest(url: source)
        if start > 0 { request.setValue("bytes=\(start)-", forHTTPHeaderField: "Range") }
        let receiver = Receiver(partial: partial, start: start, progress: progress)
        let session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                receiver.done = continuation
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    /// The session calls it on one thread at a time, and `done` is set before it begins.
    private final class Receiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        var done: CheckedContinuation<Void, any Error>?
        private let partial: URL, progress: @Sendable (Double) -> Void
        private var start: Int64, received: Int64 = 0, expected: Int64 = 0
        private var told = 0.0
        private var file: FileHandle?
        private var failure: (any Error)?

        init(partial: URL, start: Int64, progress: @escaping @Sendable (Double) -> Void) { (self.partial, self.start, self.progress) = (partial, start, progress) }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            do {
                switch status {
                case 206 where start > 0: break
                case 200: start = 0  // All of it again, whatever was asked for.
                case 416: return .cancel  // There is nothing after what is there. Whether that is the file is checked afterwards.
                default: throw Refused(status: status)
                }
                if start == 0 { FileManager.default.createFile(atPath: partial.path, contents: nil) }
                let file = try FileHandle(forWritingTo: partial)
                try file.truncate(atOffset: UInt64(start))
                try file.seekToEnd()
                (self.file, expected) = (file, start + max(0, response.expectedContentLength))
                return .allow
            } catch {
                failure = error
                return .cancel
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard failure == nil, let file else { return }
            do { try file.write(contentsOf: data) } catch {
                failure = error
                return dataTask.cancel()
            }
            received += Int64(data.count)
            let part = expected > 0 ? min(1, Double(start + received) / Double(expected)) : 0
            guard part >= told + 0.001 else { return }  // It comes in a hundred thousand pieces.
            told = part
            progress(part)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            try? file?.close()
            let isPastEnd = (task.response as? HTTPURLResponse)?.statusCode == 416
            if let error = failure ?? (isPastEnd ? nil : error) { done?.resume(throwing: error) } else { done?.resume() }
            done = nil
        }
    }
}
