import Foundation

/// Gemma 4 E4B by Google, which writes the notes of private calls on this Mac if the user downloads it.
public enum NotesModel {
    public static let name = "Gemma 4"
    /// In bytes.
    public static let size: Int64 = 4_590_807_392
    static var fileURL: URL { Engines.files.modelFolder.appending(path: "gemma-4-E4B-it-Q4_0.gguf") }
    private static var partial: URL { fileURL.appendingPathExtension("part") }
    // Pinned so the file cannot change under us.
    static let source = URL(string: "https://huggingface.co/ggml-org/gemma-4-E4B-it-GGUF/resolve/8903cb408c7df39cde2ed15fac397e6d7be92951/gemma-4-E4B-it-Q4_0.gguf")!
    static let sha256 = "a555b900214b477d8880e7832e0b8925e139b0159640036b09fe472b6f2097f2"

    static var serverBinary: String? {
        (Engines.files.llamaServer.map { [$0.path] } ?? ["/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"])
            .first(where: FileManager.default.isExecutableFile(atPath:))
    }

    public static var isDownloaded: Bool { FileManager.default.fileExists(atPath: fileURL.path) }
    /// Whether this Baruch can run it at all.
    public static var hasServer: Bool { serverBinary != nil }

    public static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        let file = fileURL
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await fetch(.init(source: source, partial: partial), to: file, sha256: sha256, size: size, progress: progress)
    }

    /// Some room has to be left for the rest of the Mac.
    static let spareSpace: Int64 = 1_000_000_000

    /// `patience` is how often it looks whether another copy of Baruch is done with it.
    static func fetch(_ download: ResumingDownload, to file: URL, sha256: String, size: Int64, freeSpace: (URL) -> Int64? = Self.freeSpace, patience: Duration = .seconds(1), progress: @escaping @Sendable (Double) -> Void) async throws {
        // Two copies that write to the same file would only damage it. The second waits, and mostly finds the model there then.
        let locked = download.partial.appendingPathExtension("lock")
        var lock = FileLock(locked)
        while lock == nil {
            progress(min(1, Double(download.size) / Double(size)))
            try await Task.sleep(for: patience)
            lock = FileLock(locked)
        }
        defer { withExtendedLifetime(lock) {} }
        if FileManager.default.fileExists(atPath: file.path), try ResumingDownload.checksum(of: file) == sha256 {
            try? FileManager.default.removeItem(at: download.partial)
            return
        }
        let needed = max(0, size - download.size) + spareSpace
        if let free = freeSpace(file.deletingLastPathComponent()), free < needed {
            let more = (needed - free).formatted(.byteCount(style: .file))
            throw TranscriberError(.noSpace, String(localized: "This Mac's disk is too full for the model. Free up \(more), then try again."))
        }
        try await download.fetch(to: file, sha256: sha256, refused: String(localized: "The model could not be downloaded."),
                                 damaged: String(localized: "The downloaded model is damaged. Please try again."), progress: progress)
        // It can be downloaded again, so backups needn't have it.
        var file = file, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    static func freeSpace(at folder: URL) -> Int64? {
        try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }

    /// With what was downloaded of it so far.
    public static func delete() throws {
        for file in [fileURL, partial] where FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }

    /// How much of the disk it takes, in bytes. A part of a download counts too.
    public static var sizeOnDisk: Int64 {
        [fileURL, partial].reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: $1.path)[.size] as? Int64) ?? 0) }
    }
}

/// llama.cpp's server with that model, from the first request to `stop`. What it is asked goes over this Mac's own connection only, and it
/// answers nobody without the key.
public actor LlamaServer {
    private let binary: String?, model: URL
    private var running: (server: LocalServer, session: URLSession)?
    private let key = UUID().uuidString + UUID().uuidString

    public init() { self.init(binary: NotesModel.serverBinary, model: NotesModel.fileURL) }
    init(binary: String?, model: URL) { (self.binary, self.model) = (binary, model) }
    deinit { running?.server.stop() }

    public struct Failure: LocalizedError {
        public enum Reason: Sendable { case notStarted, noAnswer }
        public let reason: Reason
        public let errorDescription: String?
    }

    /// The JSON object it answers with. It follows `schema`.
    public func ask(instructions: String, prompt: String, schema: String, temperature: Double = 0, seed: Int = 0, within limit: Duration) async throws -> Data {
        try Task.checkCancellation()  // A call may have started, and then this mustn't.
        let (server, session) = try await start()
        var request = URLRequest(url: server.endpoint.appending(path: "v1/chat/completions"), timeoutInterval: Double(limit.components.seconds))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "messages": [["role": "system", "content": instructions], ["role": "user", "content": prompt]],
            "temperature": temperature, "seed": seed, "max_tokens": 1500, "chat_template_kwargs": ["enable_thinking": false],
            "response_format": ["type": "json_schema", "json_schema": ["name": "notes", "strict": true, "schema": try JSONSerialization.jsonObject(with: Data(schema.utf8))]],
        ])
        struct Reply: Decodable {
            struct Choice: Decodable { struct Message: Decodable { let content: String }; let message: Message }
            let choices: [Choice]
        }
        do {
            let (data, response) = try await session.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 200, let text = try JSONDecoder().decode(Reply.self, from: data).choices.first?.message.content { return Data(text.utf8) }
        } catch {
            try Task.checkCancellation()
            if !server.isRunning { await stop() }  // The next request starts it again.
        }
        throw Failure(reason: .noAnswer, errorDescription: String(localized: "The model on this Mac didn't answer."))
    }

    private func start() async throws -> (server: LocalServer, session: URLSession) {
        if let running { return running }
        guard let binary, FileManager.default.fileExists(atPath: model.path), let port = LocalServer.freePort() else { throw Self.notStarted }
        // Never through a proxy, and nothing is kept of what is asked.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForResource = 7200
        let session = URLSession(configuration: configuration)
        // The key isn't on the command line, which every user of this Mac can read. It keeps out other users and web pages, but not the user's own
        // programs: they can read the environment of this one, as they can the saved calls. Nothing else is passed on, or the user's own settings
        // for llama.cpp would count.
        let server = try LocalServer(binary: binary, environment: ["LLAMA_API_KEY": key, "HOME": NSTemporaryDirectory(), "TMPDIR": NSTemporaryDirectory()], isKilled: true, port: port, arguments: Self.arguments(model: model, port: port))
        running = (server, session)
        do {
            guard try await server.isReady(at: "health", within: .seconds(180), asking: session) else { throw Self.notStarted }
        } catch {
            await stop()
            throw error
        }
        return (server, session)
    }

    private static var notStarted: Failure { .init(reason: .notStarted, errorDescription: String(localized: "The model on this Mac didn't start.")) }

    static func arguments(model: URL, port: UInt16) -> [String] {
        ["-m", model.path, "--host", "127.0.0.1", "--port", String(port), "-c", "16384", "-np", "1", "-ngl", "99", "--jinja",
         // The file is read, not mapped: a program that is mapping 4 GB can't even be killed for up to 3 seconds, and a call may be waiting.
         "--load-mode", "none",
         // Nothing from the web, no web page, nothing that shows what was asked, and none of it kept beside the model or in a log.
         "--offline", "--no-ui", "--no-slots", "--cache-ram", "0", "--log-disable"]
    }

    /// Returns once it is gone and its memory free again, which the next call may need. It has nothing to save, so it is killed, which
    /// takes well under a second. Asked to end, it took up to 4.5.
    public func stop() async {
        guard let (server, session) = running else { return }
        running = nil
        server.stop()
        session.invalidateAndCancel()
        // In a task of its own: in one that was cancelled, sleeping ends at once.
        await Task.detached { for _ in 0..<1000 where server.isRunning { try? await Task.sleep(for: .milliseconds(10)) } }.value
    }
}
