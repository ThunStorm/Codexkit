// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Moler",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Moler", targets: ["Moler"]),
        .executable(name: "MolerTrash", targets: ["MolerTrash"])
    ],
    targets: [
        .executableTarget(name: "Moler"),
        .executableTarget(name: "MolerTrash")
    ]
)
