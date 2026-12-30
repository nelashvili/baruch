// swift-tools-version: 6.2
import PackageDescription

// How fast the shared Swift is, to judge its port to Blood against. SwiftCore links to only the files being ported, so its
// start-up isn't that of the Mac libraries that BaruchNotes needs. See run.sh, and android.sh for a phone.
let package = Package(
    name: "CoreBench",
    platforms: [.macOS("26.0")],
    dependencies: [.package(path: "../swift")],  // Built by core/build.sh.
    targets: [
        .target(name: "SwiftCore"),
        .target(name: "BaruchNotes", dependencies: [.product(name: "BaruchBlood", package: "swift")]),
        .target(name: "BaruchVoices", dependencies: [.product(name: "BaruchBlood", package: "swift")]),
        .target(name: "BenchKit"),
        .executableTarget(name: "core-bench", dependencies: ["SwiftCore", "BenchKit"]),
        .executableTarget(name: "notes-bench", dependencies: ["BaruchNotes", "BenchKit"]),
        .executableTarget(name: "phone-check", dependencies: ["BaruchNotes", "BaruchVoices", "BenchKit"]),
    ]
)
