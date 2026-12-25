// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "TopPresentation",
    platforms: [
        .iOS(.v18)
    ],
    products: [
        .library(name: "TopPresentation", targets: ["TopPresentation"]),
    ],
    targets: [
        .target(
            name: "TopPresentation",
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "TopPresentationTests",
            dependencies: ["TopPresentation"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
    ],
    swiftLanguageModes: [.v6]
)
