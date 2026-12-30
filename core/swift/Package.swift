// swift-tools-version: 6.2
// The Blood core for Swift: what both apps call it through. `core/build.sh mac` (or android) has to build the core first.
import PackageDescription

let core = Context.packageDirectory + "/../build/"
// Set by `core/build.sh check`, which builds a core that can also be made to trap.
let checked = Context.environment["BARUCH_CORE"]

let package = Package(
    name: "BaruchBlood",
    platforms: [.macOS("26.0")],
    products: [.library(name: "BaruchBlood", targets: ["BaruchBlood"])],
    targets: [
        .systemLibrary(name: "CBaruchCore"),
        .target(name: "BaruchBlood", dependencies: ["CBaruchCore"], linkerSettings: [
            .unsafeFlags(["-L", core + (checked ?? "mac")], .when(platforms: [.macOS])),
            .unsafeFlags(["-L", core + "android"], .when(platforms: [.android])),
            .linkedLibrary("log", .when(platforms: [.android])),
        ]),
    ]
)

if checked != nil {
    package.targets += [
        // Links to the app's own files.
        .target(name: "SwiftOriginals"),
        .target(name: "CTraps"),
        .executableTarget(name: "core-check", dependencies: ["BaruchBlood", "CBaruchCore", "CTraps", "SwiftOriginals"]),
    ]
}
