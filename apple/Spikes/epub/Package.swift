// swift-tools-version: 6.0
import PackageDescription

// Spike S03: which way sets EPUB text on the iPad. Not part of the app. Run with run.sh.
let package = Package(
    name: "EpubSpike",
    platforms: [.iOS(.v17)],
    dependencies: [.package(path: "../../FolioKit")],
    targets: [.executableTarget(name: "EpubSpike", dependencies: [.product(name: "FolioLibrary", package: "FolioKit"), .product(name: "FolioCore", package: "FolioKit")], swiftSettings: [.swiftLanguageMode(.v5)])]
)
