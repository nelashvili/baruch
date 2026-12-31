// swift-tools-version: 6.2
import PackageDescription

let blood = Target.Dependency.product(name: "BaruchBlood", package: "swift")

let package = Package(
    name: "Baruch",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "Baruch", targets: ["Baruch"]),
        .executable(name: "transcribe-file", targets: ["transcribe-file"]),
        .executable(name: "baruch-mcp", targets: ["baruch-mcp"]),
    ],
    dependencies: [
        // Voice models for telling the other side's speakers apart. Only the diarizer is built: no TTS, no text engine.
        .package(url: "https://github.com/FluidInference/FluidAudio.git",
                 revision: "7e73ea3099706a21cf06e478c4440d1e9cdd0830", traits: ["Diarizer"]),
        // The part in Blood. `core/build.sh mac` has to build it first.
        .package(path: "core/swift"),
    ],
    targets: [
        .target(name: "BaruchCore", dependencies: [blood]),
        .target(name: "BaruchVoices", dependencies: [blood, .product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "voice-groups", dependencies: ["BaruchVoices"]),
        .testTarget(name: "BaruchVoicesTests", dependencies: ["BaruchVoices", blood]),
        .target(name: "BaruchKit", dependencies: [blood, "BaruchCore", "BaruchNotes", "BaruchScreen", "BaruchUI", "BaruchVoices"]),
        .executableTarget(name: "Baruch", dependencies: ["BaruchKit", "BaruchCore", "BaruchUI"]),
        .testTarget(name: "BaruchTests", dependencies: ["Baruch"]),
        // The saved calls for AI agents on this Mac. It only reads.
        .target(name: "BaruchCalls", dependencies: ["BaruchKit", "BaruchNotes"]),
        .executableTarget(name: "baruch-mcp", dependencies: ["BaruchCalls", "BaruchKit"]),
        .testTarget(name: "BaruchCallsTests", dependencies: ["BaruchCalls", "BaruchKit", "BaruchNotes"]),
        .target(name: "BaruchUI"),
        .testTarget(name: "BaruchUITests", dependencies: ["BaruchUI"]),
        .executableTarget(name: "ui-demo", dependencies: ["BaruchUI"]),
        .target(name: "BaruchNotes", dependencies: [blood]),
        .target(name: "BaruchScreen"),
        .executableTarget(name: "notes-demo", dependencies: ["BaruchNotes", "BaruchKit"]),
        .executableTarget(name: "name-speakers", dependencies: ["BaruchNotes"]),
        .executableTarget(name: "write-jargon", dependencies: [blood, "BaruchNotes"]),
        .executableTarget(name: "screen-demo", dependencies: ["BaruchScreen"]),
        .executableTarget(name: "tile-check", dependencies: ["BaruchScreen"]),
        .testTarget(name: "BaruchKitTests", dependencies: ["BaruchKit", blood]),
        .testTarget(name: "BaruchCoreTests", dependencies: ["BaruchCore", blood]),
        .testTarget(name: "BaruchNotesTests", dependencies: ["BaruchNotes", blood], exclude: ["Transcripts"]),
        .testTarget(name: "BaruchScreenTests", dependencies: ["BaruchScreen"]),
        .executableTarget(name: "FakeMeeting"),
        .executableTarget(name: "transcribe-file", dependencies: ["BaruchCore"]),
    ]
)
