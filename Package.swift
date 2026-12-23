// swift-tools-version:5.10
import PackageDescription

// Target names stay short; the product name comes from app.env.
let package = Package(
    name: "UrduPublisher",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacApp", targets: ["MacApp"]),
    ],
    targets: [
        // Reading and writing .inp files (inpage/FORMAT-NOTES.md). No UI.
        .target(name: "InpFormat"),
        // Our composition engine: lines, breaks, justification, frames (inpage/COMPOSITION-NOTES.md). No UI.
        .target(name: "Composer", dependencies: ["InpFormat"]),
        // The app.
        .executableTarget(name: "MacApp", dependencies: ["InpFormat", "Composer"]),
        .testTarget(name: "InpFormatTests", dependencies: ["InpFormat", "Composer"]),
    ]
)
