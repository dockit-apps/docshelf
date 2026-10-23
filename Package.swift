// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DocShelf",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "DocShelf",
            path: "Sources/DocShelf",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ],
    swiftLanguageModes: [.v5]
)
