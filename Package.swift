// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Murmur",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Murmur", targets: ["Murmur"])],
    targets: [
        .target(
            name: "MurmurCore",
            swiftSettings: [.unsafeFlags(["-Ounchecked"], .when(configuration: .release))]
        ),
        .executableTarget(name: "Murmur", dependencies: ["MurmurCore"]),
        .executableTarget(name: "dspcheck", dependencies: ["MurmurCore"]),
    ]
)
