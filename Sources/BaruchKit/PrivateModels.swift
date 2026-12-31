import BaruchCore
import BaruchNotes
import BaruchUI
import Foundation

/// What writes the notes of private calls: what the user chose, stored under this name.
enum PrivateModel: String { case gemma, apple }

/// Everything on this Mac that private notes need. Tests give their own, so that none of them downloads, deletes or runs the real model.
struct PrivateEngine: Sendable {
    /// Of this Mac, in bytes.
    var memory: @Sendable () -> UInt64 = { ProcessInfo.processInfo.physicalMemory }
    var hasServer: @Sendable () -> Bool = { NotesModel.hasServer }
    var isDownloaded: @Sendable () -> Bool = { NotesModel.isDownloaded }
    var sizeOnDisk: @Sendable () -> Int64 = { NotesModel.sizeOnDisk }
    var download: @Sendable (@escaping @Sendable (Double) -> Void) async throws -> Void = { try await NotesModel.download(progress: $0) }
    var delete: @Sendable () throws -> Void = { try NotesModel.delete() }
    var gemma: @Sendable () -> any LocalModel = { GemmaNotes() }
    var apple: @Sendable () -> any LocalModel = { AppleNotes() }
    /// Why Apple's model can't be used. Nil if it can.
    var appleProblem: @Sendable () -> String? = { AppleNotes.problem }
}

/// Gemma, run by llama.cpp on this Mac. It is started for the notes of one call, and is gone after them.
struct GemmaNotes: LocalModel {
    private let server: LlamaServer
    init(_ server: LlamaServer = LlamaServer()) { self.server = server }
    var isApples: Bool { false }

    func limits(takesMoreRoom: Bool) -> PrivateNotes.Limits { .init() }

    func write(_ request: LocalRequest) async throws -> Data {
        do {
            return try await server.ask(instructions: request.instructions, prompt: request.prompt, schema: request.kind.schema, temperature: request.temperature, seed: request.attempt, within: PrivateNotes.requestTimeout)
        } catch let failure as LlamaServer.Failure {
            throw ClaudeError.failed(failure.localizedDescription, failure.reason == .notStarted ? .notStarted : .noAnswer)
        }
    }

    func end() async { await server.stop() }
}

extension ClaudeError {
    /// What went wrong, for a model on this Mac: "the assistant couldn't reply" would sound like an AI elsewhere.
    var words: String {
        if case .failed(let message, _) = self { message } else { localizedDescription }
    }
}

extension AppModel {
    nonisolated static var needsAnAI: ClaudeError {
        .failed(String(localized: "Private is picked for new calls, and this call isn't private. Pick an AI on the new call screen, then try again."), .noModel)
    }
    /// It takes 5.5 GB, and with less than this the rest of the Mac would come to a stop.
    private static let memoryForGemma: UInt64 = 16 << 30
    /// Why Gemma can't be used on this Mac, whatever the user does. Nil if it can.
    var gemmaProblem: String? {
        let memory = privateEngine.memory()
        guard memory < Self.memoryForGemma else { return nil }
        return String(localized: "Gemma 4 needs a Mac with at least \(Self.memoryForGemma.formatted(.byteCount(style: .memory))) of memory, and this one has \(memory.formatted(.byteCount(style: .memory))).")
    }
    private var canUseGemma: Bool { gemmaProblem == nil && privateEngine.hasServer() }

    /// The model that writes them now, or nil while there is none.
    var modelForPrivateNotes: (any LocalModel)? {
        switch privateModel {
        case .gemma: gemma == .done && canUseGemma ? privateEngine.gemma() : nil
        case .apple: privateEngine.appleProblem() == nil ? privateEngine.apple() : nil
        case nil: nil
        }
    }

    /// What is missing for the notes of a private call that has none, as a sentence.
    var whyPrivateNotesWait: CallReport.Wait {
        if modelForPrivateNotes != nil {
            if library.privateNotes.waitsForAnother { return .init(text: String(localized: "Another open copy of \(productName) has a call or is writing notes. These come after it.")) }
            return .init(text: session.state == .idle ? String(localized: "The notes are next in line.") : String(localized: "This Mac writes the notes after the call going on."))
        }
        switch privateModel {
        case .gemma:
            if let gemmaProblem { return .init(text: String(localized: "There is only the transcript. \(gemmaProblem)"), needsModel: true) }
            if case .running = gemma { return .init(text: String(localized: "This Mac writes the notes when the model is downloaded."), needsModel: true) }
            return .init(text: String(localized: "The model that writes the notes isn't downloaded yet."), needsModel: true)
        case .apple: return .init(text: String(localized: "There is only the transcript. \(privateEngine.appleProblem() ?? "")"), needsModel: true)
        case nil: return .init(text: String(localized: "Choose the model on this Mac that writes the notes."), needsModel: true)
        }
    }

    /// Whoever never picked Private isn't bothered with it.
    public var showsPrivateSettings: Bool { setup.provider == .private || privateModel != nil }

    public var privateSetup: PrivateSetup {
        .init(choice: privateModel.map { $0 == .gemma ? .gemma : .apple }, download: gemma, canDownload: canUseGemma, gemmaProblem: gemmaProblem,
              appleProblem: privateEngine.appleProblem(), sizeOnDisk: privateEngine.sizeOnDisk())
    }

    public var privateActions: PrivateSetupActions {
        .init(download: { [self] in
            choosePrivateModel(.gemma)
            downloadGemma()
        }, cancelDownload: { [self] in cancelGemma() }, useApple: { [self] in
            choosePrivateModel(.apple)
            showsPrivateSetup = false
        }, delete: { [self] in deleteGemma() }, close: { [self] in
            // It was there already, from another copy of Baruch, and the sheet said that it writes the notes.
            if gemma == .done, canUseGemma { choosePrivateModel(.gemma) }
            showsPrivateSetup = false
        })
    }
}
