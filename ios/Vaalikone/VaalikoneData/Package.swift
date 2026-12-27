// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VaalikoneData",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "VaalikoneData", targets: ["VaalikoneData"]),
    ],
    targets: [
        .target(name: "VaalikoneData"),
        .testTarget(name: "VaalikoneDataTests", dependencies: ["VaalikoneData"]),
    ]
)
