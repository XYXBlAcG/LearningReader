// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MathKeyboard",
    platforms: [.iOS("26.0"), .macOS(.v13)],
    products: [
        .library(name: "MathEditorCore", targets: ["MathEditorCore"]),
        .library(name: "MathKeyboardUI", targets: ["MathKeyboardUI"])
    ],
    targets: [
        .target(name: "MathEditorCore"),
        .target(name: "MathKeyboardUI", dependencies: ["MathEditorCore"]),
        .testTarget(name: "MathEditorCoreTests", dependencies: ["MathEditorCore"])
    ]
)
