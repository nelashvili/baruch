import BaruchNotes
import Foundation

/// Where saved calls are kept. `CallLibrary` holds them in memory and asks the store for the rest.
public protocol CallStore: Sendable {
    /// Every saved call, in any order, and what to tell the user if some couldn't be read. Leave those alone, never delete them.
    /// Runs away from the main thread.
    func load() async -> (calls: [SavedCall], problem: String?)
    /// The call as it is saved now, which another copy of the app may have changed. Nil if there is none.
    func read(_ id: SavedCall.ID) throws -> SavedCall?
    /// Where other copies of the app would find the same calls. Nil if none can.
    var sharedFolder: URL? { get }
    /// Adds the call or replaces its earlier version. Runs on the main thread every two seconds of a call, and must be done
    /// when it returns, so it also works while quitting.
    func save(_ call: SavedCall) throws
    /// Moves the call to the Trash: that is what the user was told. Deleting a call that isn't there is not an error.
    /// `isPrivate` says what the call is now, which its file may not know yet if it couldn't be written.
    func delete(_ id: SavedCall.ID, isPrivate: Bool) throws
}

extension CallStore {
    public var sharedFolder: URL? { nil }
}

/// One JSON file for each call, readable by this user only.
public struct FolderStore: CallStore {
    public static let defaultFolder = URL.applicationSupportDirectory.appending(path: "Baruch/Calls")
    private let folder: URL
    /// The phone keeps all calls in one folder, where no AI has a way to files.
    private let keepsPrivateApart: Bool
    /// Beside the others, so that everything that keeps an AI out of it has one place to name. See `ClaudeCLI.LookUp.privateCalls`.
    private var privateFolder: URL { shared.appending(path: ClaudeCLI.LookUp.privateFolder) }
    private var shared: URL { folder.deletingLastPathComponent() }
    public var sharedFolder: URL? { shared }
    private let trash: @Sendable (URL) throws -> Void

    #if os(macOS)
    public static let isOnMac = true
    #else
    public static let isOnMac = false
    #endif

    /// `trash` is for tests, which must not fill the user's.
    public init(folder: URL = defaultFolder, trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
                keepsPrivateApart: Bool = Self.isOnMac) {
        (self.folder, self.trash, self.keepsPrivateApart) = (folder, trash, keepsPrivateApart)
    }

    @concurrent public func load() async -> (calls: [SavedCall], problem: String?) {
        func files(in folder: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
        let hidden = !keepsPrivateApart ? [] : files(in: privateFolder).filter { $0.lastPathComponent.hasSuffix("." + ClaudeCLI.LookUp.privateEnding) && !Self.isOlder($0) }
        let names = Set(hidden.map(Self.id)), readable = hidden.map { ($0, try? Self.read($0)) }
        let lines = Dictionary(readable.compactMap { file, call in call.map { (Self.id(of: file), $0.transcript.count) } }, uniquingKeysWith: max)
        let others = files(in: folder).filter { file in
            guard file.pathExtension == "json" else { return false }
            let id = Self.id(of: file)
            guard names.contains(id) else { return true }
            // From before the call was made private: Baruch ended before it could go. It is never shown, or an AI could get it.
            try? putAway(file, for: lines[id])
            return false
        }
        let read = readable + others.map { ($0, try? Self.read($0)) }
        let calls = read.compactMap(\.1), unreadable = read.filter { $0.1 == nil }
        let place = unreadable.contains { $0.0.deletingLastPathComponent().lastPathComponent != ClaudeCLI.LookUp.privateFolder } || unreadable.isEmpty ? folder : privateFolder
        let problem: String? = switch unreadable.count {
        case 0: nil
        case 1: String(localized: "1 saved call couldn't be read. Nothing was deleted: the files are in \(place.path).")
        case let count: String(localized: "\(count) saved calls couldn't be read. Nothing was deleted: the files are in \(place.path).")
        }
        return (calls, problem)
    }

    /// Whatever has the name of a private call is one, also if it only got that name in `delete`.
    private static func read(_ file: URL) throws -> SavedCall {
        var call = try JSONDecoder().decode(SavedCall.self, from: Data(contentsOf: file))
        if file.lastPathComponent.hasSuffix("." + ClaudeCLI.LookUp.privateEnding) { call.isPrivate = true }
        return call
    }

    public func read(_ id: SavedCall.ID) throws -> SavedCall? {
        for file in (keepsPrivateApart ? [true, false] : [false]).map({ file(id, isPrivate: $0) }) where FileManager.default.fileExists(atPath: file.path) { return try Self.read(file) }
        return nil
    }

    public func save(_ call: SavedCall) throws {
        let isPrivate = call.isPrivate == true && keepsPrivateApart, file = file(call.id, isPrivate: isPrivate), folder = file.deletingLastPathComponent()
        // Only this user may read what was said.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(call).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let old = self.file(call.id, isPrivate: false)
        if isPrivate, FileManager.default.fileExists(atPath: old.path) { try putAway(old, for: call.transcript.count) }  // Until then the call isn't saved as private.
    }

    /// Takes the file of a call that was made private since out of the reach of an AI. With no more in it than the private one, which has so many
    /// lines, it goes for good: an AI may read what is in the Trash. Otherwise, or if that isn't known, it is kept beside the private one under a
    /// name of its own, until the call is deleted. If neither works it stays, and an AI could
    /// still read it, so that is an error.
    private func putAway(_ file: URL, for lines: Int?) throws {
        if let lines, let old = try? Self.read(file), old.transcript.count <= lines {
            return try FileManager.default.removeItem(at: file)
        }
        let places = (1...100).lazy.map { privateFolder.appending(path: "\(Self.id(of: file)).older-\($0).\(ClaudeCLI.LookUp.privateEnding)") }
        guard let place = places.first(where: { !FileManager.default.fileExists(atPath: $0.path) }) else { throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: file.path]) }
        try FileManager.default.moveItem(at: file, to: place)
    }
    private static func isOlder(_ file: URL) -> Bool { file.lastPathComponent.contains(".older-") }

    public func delete(_ id: SavedCall.ID, isPrivate: Bool) throws {
        if keepsPrivateApart {
            // Under the name of a call that isn't private, an AI could read it in the Trash. So it gets another name first, or goes for good.
            let old = file(id, isPrivate: false), hidden = file(id, isPrivate: true), isHidden = FileManager.default.fileExists(atPath: hidden.path)
            if isPrivate || isHidden, FileManager.default.fileExists(atPath: old.path) {
                do {
                    try FileManager.default.createDirectory(at: privateFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    if isHidden { try putAway(old, for: nil) } else { try FileManager.default.moveItem(at: old, to: hidden) }
                } catch { try FileManager.default.removeItem(at: old) }
            }
            let beside = (try? FileManager.default.contentsOfDirectory(at: privateFolder, includingPropertiesForKeys: nil)) ?? []
            for file in beside where Self.isOlder(file) && Self.id(of: file) == id.uuidString { try trash(file) }
        }
        for file in (keepsPrivateApart ? [true, false] : [false]).map({ file(id, isPrivate: $0) }) {
            do { try trash(file) } catch {
                if FileManager.default.fileExists(atPath: file.path) { throw error }
            }
        }
    }

    private func file(_ id: SavedCall.ID, isPrivate: Bool) -> URL {
        isPrivate ? privateFolder.appending(path: "\(id.uuidString).\(ClaudeCLI.LookUp.privateEnding)") : folder.appending(path: "\(id.uuidString).json")
    }
    @Sendable private static func id(of file: URL) -> String { String(file.lastPathComponent.prefix { $0 != "." }).uppercased() }
}
