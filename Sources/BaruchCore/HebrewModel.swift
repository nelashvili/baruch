import Foundation

/// The optional Whisper model tuned for Hebrew by ivrit.ai.
public enum HebrewModel {
    static var fileURL: URL { Engines.files.modelFolder.appending(path: "ggml-ivrit-turbo.bin") }
    // Pinned so the file cannot change under us.
    private static let source = URL(string: "https://huggingface.co/ivrit-ai/whisper-large-v3-turbo-ggml/resolve/2130c78e4a9cb4914cc4df91a1c3031407789705/ggml-model.bin")!
    private static let sha256 = "c8090411113357097bfafc2b8e228ec1639fa7f5fe4ecb5d054ac0ccef8641b1"

    static var serverBinary: String? {
        (Engines.files.whisperServer.map { [$0.path] } ?? ["/opt/homebrew/bin/whisper-server", "/usr/local/bin/whisper-server"])
            .first(where: FileManager.default.isExecutableFile(atPath:))
    }

    public static var isDownloaded: Bool { FileManager.default.fileExists(atPath: fileURL.path) }
    public static var hasWhisper: Bool { serverBinary != nil }
    public static var isReady: Bool { isDownloaded && hasWhisper }

    public static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        let fileURL = fileURL
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await fetch(.init(source: source, partial: fileURL.appendingPathExtension("part")), to: fileURL, sha256: sha256, progress: progress)
    }

    static func fetch(_ download: ResumingDownload, to file: URL, sha256: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await download.fetch(to: file, sha256: sha256, refused: String(localized: "The Hebrew model could not be downloaded."),
                                 damaged: String(localized: "The downloaded Hebrew model is damaged. Please try again."), progress: progress)
    }

    /// Whether a download that gave up may work later without the user doing anything: the connection was lost or the server is busy, not a full disk.
    public static func mayPass(_ error: any Error) -> Bool { ResumingDownload.mayPass(error) }

    /// Runs the model once and lets it go. macOS prepares it for the graphics chip on its first start, which takes some ten
    /// seconds and would otherwise hold up the first call.
    public static func warmUp() async {
        guard isReady else { return }
        try? await WhisperServer.start(language: "he", model: fileURL).stop()
    }
}
