// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "MergeCore",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [
        .library(name: "MergeCore", targets: ["MergeCore"]),
    ],
    targets: [
        .target(name: "MergeCore"),
        .testTarget(name: "MergeCoreTests", dependencies: ["MergeCore"]),
    ]
)
