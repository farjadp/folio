// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FolioKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "FolioCore", targets: ["FolioCore"]),
        .library(name: "FolioLibrary", targets: ["FolioLibrary"]),
    ],
    targets: [
        // Pure Foundation: the Swift side of packages/core.
        .target(name: "FolioCore"),
        // Files, SQLite and PDF import. Needs an Apple system.
        .target(name: "FolioLibrary", dependencies: ["FolioCore"]),
        .testTarget(name: "FolioCoreTests", dependencies: ["FolioCore"]),
        .testTarget(name: "FolioLibraryTests", dependencies: ["FolioLibrary"], resources: [.copy("Fixtures")]),
    ]
)
