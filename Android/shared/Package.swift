// swift-tools-version: 6.2
import PackageDescription

// The part of the Mac app that Baruch for Android runs too. BaruchNotes is a link to the Mac's folder; BaruchKit and
// BaruchVoices link to the files that need no Mac. BaruchCore, BaruchUI
// and os stand in for the little those files use of the real ones.
let package = Package(
    name: "Shared",
    platforms: [.macOS("26.0")],
    products: [.library(name: "BaruchBridge", type: .dynamic, targets: ["BaruchKit"])],
    targets: [
        .target(name: "BaruchNotes"),
        .target(name: "BaruchVoices"),
        .target(name: "BaruchCore"),
        .target(name: "BaruchUI"),
        .target(name: "os"),
        .target(name: "CBridge", linkerSettings: [.linkedLibrary("android")]),
        .target(name: "BaruchKit", dependencies: ["BaruchNotes", "BaruchVoices", "BaruchCore", "BaruchUI", "os", "CBridge"]),
    ]
)
