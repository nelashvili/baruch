// swift-tools-version: 6.2
import PackageDescription

let blood = Target.Dependency.product(name: "BaruchBlood", package: "swift")

// The part of the Mac app that Baruch for Android runs too. BaruchNotes is a link to the Mac's folder; BaruchKit and
// BaruchVoices link to the files that need no Mac. BaruchCore, BaruchUI
// and os stand in for the little those files use of the real ones.
let package = Package(
    name: "Shared",
    platforms: [.macOS("26.0")],
    products: [.library(name: "BaruchBridge", type: .dynamic, targets: ["BaruchKit"])],
    // The part in Blood. `core/build.sh android` has to build it first.
    dependencies: [.package(path: "../../core/swift")],
    targets: [
        .target(name: "BaruchNotes", dependencies: [blood]),
        .target(name: "BaruchVoices", dependencies: [blood]),
        .target(name: "BaruchCore"),
        .target(name: "BaruchUI"),
        .target(name: "os"),
        .target(name: "CBridge", linkerSettings: [.linkedLibrary("android")]),
        .target(name: "BaruchKit", dependencies: [blood, "BaruchNotes", "BaruchVoices", "BaruchCore", "BaruchUI", "os", "CBridge"]),
    ]
)
