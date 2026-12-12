// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacTop",
    platforms: [.macOS("26.4")],
    products: [
        .library(name: "MacTopCore", targets: ["MacTopCore"]),
        .library(name: "MacTopSystem", targets: ["MacTopSystem"]),
        .executable(name: "MacTop", targets: ["MacTopApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .target(name: "MacTopCore"),
        .target(name: "MacTopSystem", dependencies: ["MacTopCore"]),
        .executableTarget(
            name: "MacTopApp",
            dependencies: ["MacTopCore", "MacTopSystem", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "MacTopCoreTests", dependencies: ["MacTopCore"]),
        .testTarget(name: "MacTopSystemTests", dependencies: ["MacTopSystem"]),
        .testTarget(name: "MacTopAppTests", dependencies: ["MacTopApp"])
    ],
    swiftLanguageModes: [.v5]
)
