import Foundation

/// The pure parts of AssistantModel.swift before they moved to Blood (models.blood). They answer when the core fails, and stay for one release.
struct AssistantModelInSwift {
    let id: String

    private var parts: [Substring] { id.split(separator: "-") }
    /// "gemini-neon" for "gemini-4-neon": a choice stays with its kind when a newer version comes.
    var family: String { parts.filter { $0.first?.isNumber != true }.joined(separator: "-") }
    private var version: [Int] { parts.filter { $0.first?.isNumber == true }.flatMap { $0.split(separator: ".").map { Int($0) ?? 0 } } }

    static func newest(_ models: [AssistantModel]) -> [AssistantModel] {
        let known = models.map { Self(id: $0.id) }
        return zip(models, known).filter { _, one in !known.contains { $0.family == one.family && one.version.lexicographicallyPrecedes($0.version) } }.map(\.0)
    }

    static func pick(_ id: String, from models: [AssistantModel]) -> AssistantModel? {
        models.first { $0.id == id } ?? models.first { Self(id: $0.id).family == Self(id: id).family }
    }

    static func model(for choice: String?, in offered: [AssistantModel], defaultModel: AssistantModel, lastResort: String?) -> (model: AssistantModel, isGone: Bool) {
        if let found = choice.flatMap({ pick($0, from: offered) }) { return (found, false) }
        let standIn = pick(defaultModel.id, from: offered) ?? offered.first { $0.id == lastResort } ?? offered.first
        return (standIn ?? defaultModel, choice != nil)
    }

    static func agyModels(in lines: [String]) -> [AssistantModel] {
        let listed = lines.map { $0.split(separator: "\t").map(String.init) }.filter { $0.count == 2 }
        let ids = Set(listed.map { $0[0] })
        return listed.compactMap { line in
            guard line[0].hasPrefix("gemini-"), line[0].hasSuffix("-low") else { return nil }
            let id = String(line[0].dropLast(4))
            guard ids.isSuperset(of: ["\(id)-medium", "\(id)-high"]) else { return nil }
            return .init(id, line[1].replacing(#/ \(Low\)$/#, with: ""))
        }
    }
}
