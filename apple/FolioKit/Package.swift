// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FolioKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "FolioCore", targets: ["FolioCore"]),
        .library(name: "FolioLibrary", targets: ["FolioLibrary"]),
        .library(name: "FolioAI", targets: ["FolioAI"]),
        .library(name: "FolioSync", targets: ["FolioSync"]),
    ],
    targets: [
        // Pure Foundation: the Swift side of packages/core.
        .target(name: "FolioCore"),
        // Files, SQLite, PDF and EPUB. Needs an Apple system.
        .target(name: "FolioLibrary", dependencies: ["FolioCore"], resources: [.copy("Epub/Page")]),
        // Two parts talk to the network, each only after the reader turned it on: FolioAI to an AI provider, FolioSync to the reader's own server.
        // Reading never needs either.
        .target(name: "FolioAI"),
        .target(name: "FolioSync", dependencies: ["FolioCore"]),
        .testTarget(name: "FolioAITests", dependencies: ["FolioAI"]),
        .testTarget(name: "FolioSyncTests", dependencies: ["FolioSync", "FolioLibrary"]),
        .testTarget(name: "FolioCoreTests", dependencies: ["FolioCore"]),
        .testTarget(name: "FolioLibraryTests", dependencies: ["FolioLibrary"], resources: [.copy("Fixtures")]),
    ]
)
