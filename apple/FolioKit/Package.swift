// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FolioKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "FolioCore", targets: ["FolioCore"]),
        .library(name: "FolioLibrary", targets: ["FolioLibrary"]),
        .library(name: "FolioAI", targets: ["FolioAI"]),
    ],
    targets: [
        // Pure Foundation: the Swift side of packages/core.
        .target(name: "FolioCore"),
        // Files, SQLite, PDF and EPUB. Needs an Apple system.
        .target(name: "FolioLibrary", dependencies: ["FolioCore"], resources: [.copy("Epub/Page")]),
        // The only code that talks to the network, and only when the reader asks. Reading never needs it.
        .target(name: "FolioAI"),
        .testTarget(name: "FolioAITests", dependencies: ["FolioAI"]),
        .testTarget(name: "FolioCoreTests", dependencies: ["FolioCore"]),
        .testTarget(name: "FolioLibraryTests", dependencies: ["FolioLibrary"], resources: [.copy("Fixtures")]),
    ]
)
