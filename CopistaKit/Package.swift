// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CopistaKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CopistaKit", targets: ["CopistaKit"]),
        .executable(name: "copista-cli", targets: ["copista-cli"]),
    ],
    targets: [
        .target(
            name: "CopistaKit",
            resources: [.copy("Resources")],
            // The pixel loops run on every live frame (20 megapixels, ten times a second): unoptimised, as in a
            // Debug build, they take a dozen cores; optimised, a few per cent of one.
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]
        ),
        .executableTarget(name: "copista-cli", dependencies: ["CopistaKit"]),
        .testTarget(
            name: "CopistaKitTests",
            // copista-cli too: the test of the lock between processes runs it as the other processes.
            dependencies: ["CopistaKit", "copista-cli"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
