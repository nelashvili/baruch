import BaruchBlood
import Foundation
import Synchronization

/// A model the user can pick for notes and answers.
public struct AssistantModel: Equatable, Sendable, Identifiable {
    /// What the program calls it. For Antigravity without the effort, which is part of its names there and goes in `--effort`.
    public var id: String
    public var name: String

    public init(_ id: String, _ name: String) { (self.id, self.name) = (id, name) }

    /// "gemini-neon" for "gemini-4-neon": a choice stays with its kind when a newer version comes.
    var family: String { CoreFunction.modelFamily.ask { $0.put(id) } read: { try $0.text() } orSwift: { AssistantModelInSwift(id: id).family } }

    /// The newest of each kind, in the order they came.
    static func newest(_ models: [Self]) -> [Self] {
        CoreFunction.newestModels.ask { $0.put(models.map(\.id)) } read: { try $0.list { try $0.item(of: models) } } orSwift: { AssistantModelInSwift.newest(models) }
    }

    /// The one with this id, or else the newest of its kind.
    static func pick(_ id: String, from models: [Self]) -> Self? {
        CoreFunction.pickModel.ask {
            $0.put(id)
            $0.put(models.map(\.id))
        } read: { try $0.optional { try $0.item(of: models) } } orSwift: { AssistantModelInSwift.pick(id, from: models) }
    }
}

extension ClaudeCLI.Provider {
    /// What is offered while the program hasn't said what it has. The first is the default. Tests/model-check.sh
    /// tries each with the real program.
    public var knownModels: [AssistantModel] {
        switch self {
        case .claude: [.init("claude-sonnet-5-6", "Sonnet 5.6"), .init("claude-opus-5-6", "Opus 5.6"), .init("claude-haiku-5-5", "Haiku 5.5")]
        case .codex: [.init("gpt-6.2-sol", "GPT-6.2-Sol"), .init("gpt-6.3-astra", "GPT-6.3-Astra"), .init("gpt-6-luna", "GPT-6-Luna")]
        case .agy: [.init("gemini-4-neon", "Gemini Neon"), .init("gemini-4-carbon", "Gemini Carbon"), .init("gemini-helium", "Gemini Helium"),
                    .init("gemini-4-hydrogen", "Gemini Hydrogen")]
        // A token of Sol costs 20 times one of Luna, so Sol is only for who picks it. Copilot has no command that lists its models.
        case .copilot: [.init("gpt-6-luna", "GPT-6 Luna"), .init("gpt-6.2-sol", "GPT-6.2 Sol"), .init("auto", String(localized: "Copilot's choice"))]
        }
    }

    /// Whether the program can say what it has (`ClaudeCLI.listModels`).
    public var listsModels: Bool { self == .codex || self == .agy }

    public var defaultModel: AssistantModel { knownModels[0] }

    /// When not even the default is there. Nil leaves it to the program, which Codex and Antigravity allow.
    var lastResort: String? {
        switch self {
        case .claude: "sonnet"
        case .copilot: "auto"
        case .codex, .agy: nil
        }
    }

    /// The model for the user's choice, which is nil if there is none. `offered` is what the program listed. `isGone` if it has nothing
    /// like the choice.
    public func model(for choice: String?, in offered: [AssistantModel]) -> (model: AssistantModel, isGone: Bool) {
        let (defaultModel, lastResort) = (defaultModel, lastResort)
        return CoreFunction.chooseModel.ask {
            $0.put(choice)
            $0.put(offered.map(\.id))
            $0.put(defaultModel.id)
            $0.put(lastResort)
        } read: {
            (try $0.optional { try $0.item(of: offered) } ?? defaultModel, try $0.bool())
        } orSwift: { AssistantModelInSwift.model(for: choice, in: offered, defaultModel: defaultModel, lastResort: lastResort) }
    }
}

/// The program doesn't have the model, or not for this account. It says so before it answers anything.
struct ModelMissing: Error { let model: String }

extension ClaudeCLI {
    /// Models that turned out to be missing, by program or account, so only the first request asks in vain.
    private static let missing = Mutex<Set<String>>([])
    private func key(_ model: String) -> String { (provider == .copilot ? copilotLogin()?.key ?? "" : executable.path) + " " + model }

    /// Nil leaves it to the program.
    func model(for request: AssistantRequest) -> String? {
        if provider == .claude {
            if case .sideAgent = request.tools { return sideAgentModel }
            if request.isAboutCall { return matterModel }
            if request.isSmall { return smallModel }
        }
        return [model, provider.defaultModel.id].first { model in Self.missing.withLock { !$0.contains(key(model)) } } ?? provider.lastResort
    }

    /// Remembers that the model isn't there. True if another can take its place.
    func goesOn(without model: String, for request: AssistantRequest) -> Bool {
        let isNew = Self.missing.withLock { $0.insert(key(model)).inserted }
        stopWaiting()  // They wait with the model that isn't there.
        if isNew { onMissingModel(model) }
        return self.model(for: request) != model
    }

    /// The models to pick from, as the program lists them. Nil if it has no list, or none that could be read in time.
    public func listModels(timeout: Duration = .seconds(15)) async -> [AssistantModel]? {
        let arguments: [String]
        switch provider {
        case .claude, .copilot: return nil
        case .codex: arguments = Self.codexModelList
        case .agy: arguments = Self.agyModelList
        }
        var lines: [String] = []
        do {
            for try await item in try launch(arguments, timeout: timeout) {
                switch item {
                case .line(let line): lines.append(line)
                case .exit(let code, _): guard code == 0 else { return nil }
                }
            }
        } catch { return nil }
        let models = provider == .codex ? Self.codexModels(in: lines.joined(separator: "\n")) : Self.agyModels(in: lines)
        return Task.isCancelled || models.isEmpty ? nil : AssistantModel.newest(models)
    }

    static let codexModelList = ["debug", "models"], agyModelList = ["models"]

    static func codexModels(in json: String) -> [AssistantModel] {
        struct List: Decodable {
            struct Model: Decodable { let slug: String, display_name, visibility: String? }
            let models: [Model]
        }
        let list = try? JSONDecoder().decode(List.self, from: Data(json.utf8))
        return (list?.models ?? []).filter { $0.visibility == "list" }.map { .init($0.slug, $0.display_name ?? $0.slug) }
    }

    /// Lines such as "gemini-4-neon-low⇥Gemini Neon (Low)". Only those with every effort that Baruch asks for, and only Gemini: with agy 1.6.5
    /// its Claude models put the whole of the notes, decisions and all, in the summary.
    static func agyModels(in lines: [String]) -> [AssistantModel] {
        CoreFunction.agyModels.ask { $0.put(lines) } read: { try $0.list { AssistantModel(try $0.text(), try $0.text()) } } orSwift: { AssistantModelInSwift.agyModels(in: lines) }
    }
}

extension Unpacker {
    /// One of these, by its place.
    fileprivate mutating func item<Item>(of items: [Item]) throws -> Item {
        let place = try count()
        guard items.indices.contains(place) else { throw CoreError.unreadable }
        return items[place]
    }
}
