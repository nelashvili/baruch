import CryptoKit
import Foundation
import Security

/// A version of Baruch published on GitHub.
struct Release: Equatable {
    var version: Version
    var file: URL
    var sha256: String

    static let page = URL(string: "https://github.com/nelashvili/baruch/releases/latest")!
    static let feed = URL(string: "https://api.github.com/repos/nelashvili/baruch/releases?per_page=100")!

    /// The highest version above `current` that has an update for the Mac. Android's releases are in the same list, so the
    /// version is read from the file's name, not the release's.
    static func newest(in json: Data, above current: Version) throws -> Release? {
        struct Listed: Decodable {
            struct Asset: Decodable { var name: String; var browser_download_url: URL; var digest: String? }
            var draft, prerelease: Bool
            var assets: [Asset]
        }
        return try JSONDecoder().decode([Listed].self, from: json).filter { !$0.draft && !$0.prerelease }.flatMap(\.assets).compactMap { asset in
            guard let name = asset.name.wholeMatch(of: /Baruch-([0-9.]+)-update\.zip/), let version = Version(String(name.1)), version > current,
                  let digest = asset.digest?.wholeMatch(of: /sha256:([0-9a-f]{64})/) else { return nil }
            return Release(version: version, file: asset.browser_download_url, sha256: String(digest.1))
        }
        .max { $0.version < $1.version }
    }

    static func sha256(of file: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether this running app is a Developer ID-signed bundle, checked without consulting any test flags.
    static let isPublished: Bool = {
        let id = Bundle.main.bundleIdentifier ?? ""
        return Bundle.main.bundleURL.pathExtension == "app" && isGenuine(Bundle.main.bundleURL, id: id, isNotarized: false)
    }()

    /// Whether `url` is a valid HTTPS download link for Baruch's own GitHub releases.
    static func isOfficialDownload(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com" && url.port == nil && url.user == nil
            && url.standardized.path.hasPrefix("/nelashvili/baruch/releases/download/")
    }

    /// Whether the app was signed by Baruch's developer for giving to others, and hasn't changed since. `isNotarized` also asks
    /// for Apple's approval.
    static func isGenuine(_ app: URL, id: String, isNotarized: Bool) -> Bool {
        // The two fields are what Apple puts in Developer ID certificates.
        let rule = """
            anchor apple generic and identifier "\(id)" and certificate 1[field.1.2.840.113635.100.6.2.6] exists \
            and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "2Q65L9T2RX"
            """ + (isNotarized ? " and notarized" : "")
        var code: SecStaticCode?, requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess else { return false }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
}

/// Such as 0.3 or 0.3.1. 0.3 and 0.3.0 are the same.
struct Version: Comparable, CustomStringConvertible {
    let description: String
    private let parts: [Int]

    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (2...3).contains(parts.count), !parts.contains(nil) else { return nil }
        description = text
        self.parts = (parts.compactMap(\.self) + [0]).prefix(3).map(\.self)
    }

    static func == (a: Version, b: Version) -> Bool { a.parts == b.parts }
    static func < (a: Version, b: Version) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}
