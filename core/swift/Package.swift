// swift-tools-version: 6.2
// The trial of the Blood core next to the Swift it is ported from. A package of its own, so that the app's build and
// tests don't need Blood. Run `core/build.sh mac` first.
import PackageDescription

let library = Context.packageDirectory + "/../build/mac"

let package = Package(
    name: "BaruchCoreTrial",
    platforms: [.macOS("26.0")],
    targets: [
        .systemLibrary(name: "CBaruchCore"),
        .target(name: "BaruchBlood", dependencies: ["CBaruchCore"], linkerSettings: [.unsafeFlags(["-L", library])]),
        // Links to the app's own files.
        .target(name: "SwiftOriginals"),
        .executableTarget(name: "core-check", dependencies: ["BaruchBlood", "CBaruchCore", "SwiftOriginals"]),
    ]
)
