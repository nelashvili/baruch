#if os(macOS)
import AppKit
import BaruchBlood
import NaturalLanguage
import PDFKit
import UniformTypeIdentifiers
#else
import BaruchBlood
import Foundation
#endif

/// A file the user gave for a call. Its text is read here, on this Mac, and kept in memory only.
public struct CallFile: Identifiable, Equatable, Sendable {
    /// Bigger files are refused, not cut: a part that is silently missing would look like "it isn't in there".
    public static let maximumBytes = 50_000_000
    /// About 700 full pages.
    public static let maximumCharacters = 2_000_000
    /// At once, for one call.
    public static let maximumCount = 10

    public enum Failure: Error, Equatable, Sendable {
        case missing, unreadable, folder, unsupported, tooBig, noText
        /// A PDF of pictures of pages.
        case scanned
        case locked
        /// In a folder with keys or passwords, which Baruch never reads.
        case keys
    }

    /// A piece short enough to send with others.
    struct Part: Sendable {
        var page: Int?
        var heading: String?
        var line: Int?
        let text: String
        /// Counted once: for a long file in Hebrew it takes a while, and every answer needs it.
        let length: Int

        init(page: Int?, heading: String?, line: Int?, text: String, length: Int? = nil) {
            (self.page, self.heading, self.line, self.text, self.length) = (page, heading, line, text, length ?? text.count)
        }
    }

    public let id: UUID
    public let name: String
    /// Nil for a file without pages.
    public let pages: Int?
    /// Pages of a PDF that are only a picture, so nothing in them can be found.
    public let pagesWithoutText: Int
    /// In English, for the model: a query has to be in the language of the file.
    let language: String?
    let parts: [Part]
    let index: FileIndex

    public static func == (a: CallFile, b: CallFile) -> Bool { a.id == b.id }

    /// Takes up to a few seconds for a long one, so not on the main thread.
    public init(id: UUID = UUID(), reading link: URL) throws(Failure) {
        // What it is and where is asked of the file itself, not of a link to it.
        let url = link.resolvingSymlinksInPath()
        guard !Self.holdsKeys(link), !Self.holdsKeys(url) else { throw .keys }
        guard FileManager.default.fileExists(atPath: url.path) else { throw .missing }
        guard let facts = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isDirectoryKey]) else { throw .unreadable }
        guard facts.isDirectory != true else { throw .folder }
        guard facts.isRegularFile == true, let size = facts.fileSize else { throw .unreadable }
        guard let type = Self.type(of: url) else { throw .unsupported }
        guard size <= Self.maximumBytes else { throw .tooBig }
        guard let data = try? Data(contentsOf: url) else { throw .unreadable }

        let content: Text, pages: Int?
        var empty = 0
        switch type {
        #if os(macOS)
        case .pdf:
            guard let document = PDFDocument(data: data) else { throw .unreadable }
            guard !document.isLocked else { throw .locked }
            var blocks: [Block] = [], length = 0
            for number in 0..<document.pageCount {
                let text = autoreleasepool { document.page(at: number)?.string ?? "" }.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { empty += 1 }
                length += text.count
                guard length <= Self.maximumCharacters else { throw .tooBig }
                blocks.append(Block(page: number + 1, text: text))
            }
            // A scan often has a page number or a stamp as text.
            guard length >= 20 || empty == 0 && length > 0 else { throw .scanned }
            (content, pages) = (.blocks(blocks), document.pageCount)
        case .rich(let kind):
            // The type is named, never guessed: HTML, for one, could load things from the web.
            guard let text = try? NSAttributedString(data: data, options: [.documentType: kind], documentAttributes: nil) else { throw .unreadable }
            guard text.length <= Self.maximumCharacters else { throw .tooBig }
            (content, pages) = (.blocks(Self.blocks(text)), nil)
        #endif
        case .plain:
            guard let text = Self.decode(data) else { throw .unreadable }
            guard text.count <= Self.maximumCharacters else { throw .tooBig }
            (content, pages) = (.plain(text, isMarkdown: ["md", "markdown"].contains(url.pathExtension.lowercased())), nil)
        }

        try self.init(id: id, name: link.lastPathComponent, content: content, pages: pages, pagesWithoutText: empty)
    }

    #if os(Android)
    /// Text that Kotlin already read. `pages` has one text for a file without pages.
    public init(name: String, pages: [String], isPaged: Bool, isMarkdown: Bool) throws(Failure) {
        let length = pages.reduce(0) { $0 + $1.count }
        guard length <= Self.maximumCharacters else { throw .tooBig }
        guard isPaged else {
            try self.init(id: UUID(), name: name, content: .plain(pages.joined(separator: "\n"), isMarkdown: isMarkdown), pages: nil, pagesWithoutText: 0)
            return
        }
        let texts = pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }, empty = texts.count(where: \.isEmpty)
        // A scan often has a page number or a stamp as text.
        guard length >= 20 || empty == 0 && length > 0 else { throw .scanned }
        try self.init(id: UUID(), name: name, content: .blocks(texts.enumerated().map { Block(page: $0 + 1, text: $1) }), pages: pages.count, pagesWithoutText: empty)
    }
    #endif

    /// For tests: a file with only this in it.
    init(name: String, text: String) throws(Failure) { try self.init(id: UUID(), name: name, content: .plain(text, isMarkdown: false), pages: nil, pagesWithoutText: 0) }

    private init(id: UUID, name link: String, content: Text, pages: Int?, pagesWithoutText empty: Int) throws(Failure) {
        let parts = Self.parts(content)
        guard !parts.isEmpty else { throw .noText }
        self.id = id
        // It is shown, sent and saved, so it stays one short line.
        name = String(link.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(120))
        self.pages = pages
        pagesWithoutText = empty
        self.parts = parts
        index = FileIndex { parts.map { [$0.heading, $0.text].compactMap { $0 }.joined(separator: " ") } }
        #if os(macOS)
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(parts.prefix(8).map(\.text).joined(separator: "\n").prefix(4_000)))
        language = recognizer.dominantLanguage.flatMap { Locale(identifier: "en").localizedString(forLanguageCode: $0.rawValue) }
        #else
        language = nil
        #endif
    }

    /// The same places that a lookup in the user's files may not read (`LookUp.deniedReads`).
    static func holdsKeys(_ url: URL, home: String = NSHomeDirectory()) -> Bool {
        #if os(macOS)
        var path = url.standardizedFileURL.path
        // Another way to write the same place.
        if path.hasPrefix("/System/Volumes/Data/") { path.removeFirst("/System/Volumes/Data".count) }
        let homes = Set([home, URL(filePath: home).resolvingSymlinksInPath().path])
        return ClaudeCLI.LookUp.deniedReads.contains { rule in
            let pattern = rule.dropFirst("Read(".count).dropLast()
            let patterns = pattern.hasPrefix("~") ? homes.map { $0 + pattern.dropFirst() } : [String(pattern.dropFirst())]
            // `*` matches slashes too here. The Mac's disk doesn't tell capitals apart.
            return patterns.contains { fnmatch($0, path, FNM_CASEFOLD) == 0 }
        }
        #else
        return false  // Android keeps every app's files apart, so none of those can be reached.
        #endif
    }

    // MARK: Kinds of files

    #if os(macOS)
    private enum Kind { case pdf, rich(NSAttributedString.DocumentType), plain }
    private static let word = "org.openxmlformats.wordprocessingml.document"

    /// What the picker offers.
    public static let types: [UTType] = [.pdf, .rtf, UTType(word), .plainText, .commaSeparatedText, .json].compactMap { $0 }

    /// Whether the ending is one of a file that can be read.
    public static func isSupported(_ url: URL) -> Bool { type(of: url) != nil }

    private static func type(of url: URL) -> Kind? {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return nil }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .rtf) { return .rich(.rtf) }
        if type.identifier == word { return .rich(.officeOpenXML) }
        return type.conforms(to: .plainText) || type.conforms(to: .commaSeparatedText) || type.conforms(to: .json) ? .plain : nil
    }
    #else
    /// Baruch for Android reads only plain text here so far.
    private enum Kind { case plain }
    public static func isSupported(_ url: URL) -> Bool { type(of: url) != nil }
    private static func type(of url: URL) -> Kind? {
        ["txt", "text", "md", "markdown", "csv", "json", "log"].contains(url.pathExtension.lowercased()) ? .plain : nil
    }
    #endif

    private static func decode(_ data: Data) -> String? {
        var text = String(data: data, encoding: .utf8)
        if text == nil {
            #if os(macOS)
            var found: NSString?
            let encoding = NSString.stringEncoding(for: data, encodingOptions: [.allowLossyKey: false], convertedString: &found, usedLossyConversion: nil)
            text = encoding == 0 ? nil : found as String?
            #endif
        }
        // Another kind of file with the wrong ending.
        guard let text, !text.unicodeScalars.prefix(4_000).contains("\0") else { return nil }
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    // MARK: Parts

    struct Block {
        var page: Int?, heading: String?, line: Int?
        var text: String
    }
    /// What was read of a file: one text, or pieces that could be told apart.
    enum Text { case plain(String, isMarkdown: Bool), blocks([Block]) }

    #if os(macOS)
    /// A short line that is bold, or bigger than most of the text, is a heading.
    private static func blocks(_ text: NSAttributedString) -> [Block] {
        var sizes: [CGFloat: Int] = [:]
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { font, range, _ in
            if let font = font as? NSFont { sizes[font.pointSize, default: 0] += range.length }
        }
        let usual = sizes.max { $0.value < $1.value }?.key ?? 12
        var blocks: [Block] = [], heading: String?, lines: [String] = []
        let string = text.string as NSString
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: .byParagraphs) { line, range, _, _ in
            guard let line = line?.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "\u{FFFC}"))), !line.isEmpty else { return }
            let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
            let stands = font.map { $0.pointSize > usual + 0.5 || $0.fontDescriptor.symbolicTraits.contains(.bold) } ?? false
            if stands, line.count <= 100, !line.hasSuffix(".") {
                blocks.append(Block(heading: heading, text: lines.joined(separator: "\n")))
                (heading, lines) = (line, [])
            } else { lines.append(line) }
        }
        blocks.append(Block(heading: heading, text: lines.joined(separator: "\n")))
        return blocks
    }
    #endif

    /// In pieces of at most 1,200 characters, cut between paragraphs, lines or words. A line or a heading says where in a text each is.
    static func parts(_ text: Text) -> [Part] {
        let length = switch text {
        case .plain(let text, _): text.utf8.count
        case .blocks(let blocks): blocks.reduce(0) { $0 + $1.text.utf8.count + 64 }
        }
        return CoreFunction.fileParts.ask(room: length + length / 4 + 1024) {
            switch text {
            case .plain(let text, let isMarkdown):
                $0.put(count: 0)
                $0.put(text)
                $0.put(isMarkdown)
            case .blocks(let blocks):
                $0.put(count: 1)
                $0.put(blocks) {
                    $0.put($1.page)
                    $0.put($1.heading)
                    $0.put($1.line)
                    $0.put($1.text)
                }
            }
        } read: {
            try $0.list {
                Part(page: try $0.optional { try $0.number() }, heading: try $0.optional { try $0.text() }, line: try $0.optional { try $0.number() }, text: try $0.text(), length: try $0.count())
            }
        } orSwift: { partsInSwift(text) }
    }

    /// The name without its ending.
    var stem: String { (name as NSString).deletingPathExtension }

    /// Where a part is, for the user: the file, and the page, heading or line.
    func source(of part: Int) -> String {
        let part = parts[part]
        if let page = part.page { return String(localized: "\(name), page \(page)") }
        if let heading = part.heading { return "\(name), \(heading)" }
        if let line = part.line, line > 1 { return String(localized: "\(name), from line \(line)") }
        return name
    }
}
