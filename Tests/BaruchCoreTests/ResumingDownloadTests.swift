import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import BaruchCore

/// Stands in for the server. Each step says how much of the rest it sends, and how it ends.
private final class FakeServer: URLProtocol, @unchecked Sendable {
    enum Step { case send(Int, thenFails: Bool), ignoresRange, status(Int) }
    static let state = Mutex<(file: Data, steps: [Step], ranges: [String?], partial: URL?)>((Data(), [], [], nil))

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let range = request.value(forHTTPHeaderField: "Range")
        let (file, step) = Self.state.withLock { state in
            state.ranges.append(range)
            return (state.file, state.steps.isEmpty ? Step.send(.max, thenFails: false) : state.steps.removeFirst())
        }
        var start = range.flatMap { Int($0.dropFirst("bytes=".count).dropLast()) } ?? 0, status = start > 0 ? 206 : 200, count = Int.max, fails = false
        switch step {
        case .send(let some, let thenFails): (count, fails) = (some, thenFails)
        case .ignoresRange: (start, status) = (0, 200)
        case .status(let other): (status, count) = (other, 0)
        }
        if start >= file.count { (status, count) = (416, 0) }
        let rest = file.dropFirst(start)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Length": "\(rest.count)"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(rest.prefix(count)))
        if fails {
            // Not before what was sent is written, or it is dropped.
            let partial = Self.state.withLock { $0.partial }
            for _ in 0..<500 where count > 0 && (try? Data(contentsOf: partial!).count) ?? 0 < start + count { Thread.sleep(forTimeInterval: 0.01) }
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        } else { client?.urlProtocolDidFinishLoading(self) }
    }
}

@Suite(.serialized)
struct ResumingDownloadTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-download-\(UUID().uuidString)")
    private let content = Data((0..<100_000).map { UInt8(truncatingIfNeeded: $0 * 7) })
    private var file: URL { folder.appending(path: "model") }
    private var partial: URL { folder.appending(path: "model.part") }

    private func fetch(_ steps: [FakeServer.Step], sha256: String? = nil, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FakeServer.state.withLock { $0 = (content, steps, [], partial) }
        let download = ResumingDownload(source: URL(string: "https://example.com/model")!, partial: partial, waits: [.milliseconds(1), .milliseconds(1)])
        download.configuration.protocolClasses = [FakeServer.self]
        try await HebrewModel.fetch(download, to: file, sha256: sha256 ?? SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined(), progress: progress)
    }
    private var ranges: [String?] { FakeServer.state.withLock { $0.ranges } }

    @Test func goesOnWhereItStopped() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let told = Mutex<[Double]>([])
        try await fetch([.send(30_000, thenFails: true), .send(20_000, thenFails: true)]) { part in told.withLock { $0.append(part) } }
        #expect(ranges == [nil, "bytes=30000-", "bytes=50000-"])
        #expect(try Data(contentsOf: file) == content && !FileManager.default.fileExists(atPath: partial.path))
        #expect(told.withLock { $0 == $0.sorted() && $0.last == 1 })
    }

    @Test func givesUpAfterAWhileAndGoesOnTheNextTime() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        await #expect(throws: URLError.self) { try await fetch([.send(30_000, thenFails: true)] + Array(repeating: .send(0, thenFails: true), count: 5)) }
        #expect(ranges.count == 4)  // The one that brought something, and three in a row that didn't.
        try await fetch([])
        #expect(ranges == ["bytes=30000-"] && (try? Data(contentsOf: file)) == content)
    }

    @Test func startsAgainOnlyWhenTheServerDoes() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try await fetch([.send(30_000, thenFails: true), .status(503), .ignoresRange])
        #expect(try Data(contentsOf: file) == content && ranges.count == 3)
    }

    @Test func aFileThatIsGoneIsNotAskedForAgain() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        await #expect(throws: TranscriberError.self) { try await fetch([.status(404)]) }
        #expect(ranges.count == 1 && !FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aDamagedFileIsDeletedAndNotUsed() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        await #expect(throws: TranscriberError.self) { try await fetch([], sha256: "0") }
        #expect(!FileManager.default.fileExists(atPath: file.path) && !FileManager.default.fileExists(atPath: partial.path))
    }

    @Test func oneThatWasWholeAlreadyIsOnlyChecked() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try content.write(to: partial)
        try await fetch([])
        #expect(try Data(contentsOf: file) == content)
    }
}
