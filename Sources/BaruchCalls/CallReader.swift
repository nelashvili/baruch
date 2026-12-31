import BaruchKit
import BaruchNotes
import Foundation

/// Reads saved calls for AI agents outside Baruch. There is no code here that writes, moves or deletes one.
public struct CallReader: Sendable {
    public struct Call: Sendable {
        public let call: SavedCall
        public let isPrivate: Bool
        /// Its final notes aren't there, and it was saved not long ago: it may still go on, or they are being written. A call is only saved
        /// when something new was said, so a quiet one can look old.
        public let isRecent: Bool
    }

    public struct Found: Sendable {
        /// Newest first.
        public var calls: [Call] = []
        public var unreadable = 0
    }

    /// Why nothing is given out: whether calls are private can't be told.
    struct CantTell: Error {}

    static let privateFolder = ClaudeCLI.LookUp.privateFolder, privateEnding = "." + ClaudeCLI.LookUp.privateEnding
    private let folder: URL
    private let mayReadPrivate: @Sendable () -> Bool

    /// `folder` has the folders of the calls. `mayReadPrivate` is asked again for every request, so turning it off holds at once.
    public init(folder: URL, mayReadPrivate: @escaping @Sendable () -> Bool) { (self.folder, self.mayReadPrivate) = (folder, mayReadPrivate) }

    public func all() throws -> Found { try read(only: nil) }

    /// Nil also for a private call while those are closed: that there is one is private too.
    public func call(_ id: UUID) throws -> Call? { try read(only: id).calls.first }

    private func read(only id: UUID?) throws -> Found {
        var found = Found()
        var unreadable: Set<UUID> = []
        let isOpen = mayReadPrivate()
        func add(_ file: URL, isPrivate: Bool) {
            guard let name = Self.id(of: file), id == nil || name == id else { return }
            guard isOpen || !isPrivate else { return }
            let (read, isMarked) = Self.read(file)
            guard isOpen || !isMarked else { return }
            guard var call = read, call.id == name else { unreadable.insert(name); return }
            let isRecent = call.final == nil && Date().timeIntervalSince(call.began + call.duration) < 7200
            if isPrivate || isMarked { call.isPrivate = true }  // The name of its file is enough.
            found.calls.append(Call(call: call, isPrivate: isPrivate || isMarked, isRecent: isRecent))
        }
        // Baruch puts none with a private name there, but someone could.
        let open = try files(in: "Calls", ending: ".json"), misplaced = open.filter { $0.lastPathComponent.hasSuffix(Self.privateEnding) }
        for file in open where !misplaced.contains(file) { add(file, isPrivate: false) }
        // Only now: a call that was made private while the others were read is in there. Its earlier copy may have stayed behind.
        let hidden = try files(in: Self.privateFolder, ending: Self.privateEnding)
        let names = Set((hidden + misplaced).compactMap(Self.id)), inFolder = Set(hidden.filter { !Self.isOlder($0) }.compactMap(Self.id))
        found.calls.removeAll { names.contains($0.call.id) }
        unreadable.subtract(names)  // Or their number would tell of a private call.
        // Earlier versions that were put away stay beside the call.
        if isOpen {
            for file in hidden + misplaced.filter({ !inFolder.contains(Self.id(of: $0) ?? UUID()) }) where !Self.isOlder(file) { add(file, isPrivate: true) }
        }
        found.unreadable = unreadable.count
        found.calls.sort { $0.call.began > $1.call.began }
        return found
    }

    /// Throws if the folder is there and can't be listed.
    private func files(in name: String, ending: String) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: folder.appending(path: name), includingPropertiesForKeys: [.isRegularFileKey])
                .filter { $0.lastPathComponent.hasSuffix(ending) }
        } catch CocoaError.fileReadNoSuchFile { return [] } catch { throw CantTell() }
    }

    private static func isOlder(_ file: URL) -> Bool { file.lastPathComponent.contains(".older-") }
    private static func id(of file: URL) -> UUID? { UUID(uuidString: String(file.lastPathComponent.prefix { $0 != "." })) }

    /// The call, if it can be read, and whether the file says that it is private. A link could lead to a private one, so it isn't followed.
    private static func read(_ file: URL) -> (call: SavedCall?, isPrivate: Bool) {
        /// Decoded in one go: the files are long.
        struct Marked: Decodable {
            var call: SavedCall?, isPrivate: Bool
            enum Key: CodingKey { case isPrivate }
            init(from decoder: any Decoder) throws {
                // Anything there but a plain no counts as yes.
                let fields = try decoder.container(keyedBy: Key.self)
                isPrivate = try fields.contains(.isPrivate) && !fields.decodeNil(forKey: .isPrivate) && (try? fields.decode(Bool.self, forKey: .isPrivate)) != false
                call = try? SavedCall(from: decoder)
            }
        }
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true, let data = try? Data(contentsOf: file),
              let marked = try? JSONDecoder().decode(Marked.self, from: data) else { return (nil, false) }
        return (marked.call, marked.isPrivate)
    }
}
