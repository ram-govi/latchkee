// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Latchkee",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LatchkeeCore", targets: ["LatchkeeCore"]),
        .library(name: "LatchkeeModel", targets: ["LatchkeeModel"]),
        .library(name: "LatchkeeSecurity", targets: ["LatchkeeSecurity"]),
        .library(name: "LatchkeeSearch", targets: ["LatchkeeSearch"]),
    ],
    targets: [
        // Vendored reference libargon2 (portable ref.c only). See Sources/CArgon2/VERSION.
        .target(
            name: "CArgon2",
            exclude: ["LICENSE", "VERSION"],
            cSettings: [.headerSearchPath(".")]
        ),
        .target(
            name: "LatchkeeCore",
            dependencies: ["CArgon2"],
            linkerSettings: [.linkedLibrary("z")]
        ),
        .target(name: "LatchkeeModel", dependencies: ["LatchkeeCore"]),
        .target(name: "LatchkeeSecurity", dependencies: ["LatchkeeCore"]),
        .target(name: "LatchkeeSearch", dependencies: ["LatchkeeModel"]),
        .testTarget(
            name: "LatchkeeCoreTests",
            dependencies: ["LatchkeeCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "LatchkeeModelTests",
            dependencies: ["LatchkeeModel", "LatchkeeCore"]
        ),
        .testTarget(
            name: "LatchkeeSecurityTests",
            dependencies: ["LatchkeeSecurity", "LatchkeeCore"]
        ),
        .testTarget(
            name: "LatchkeeSearchTests",
            dependencies: ["LatchkeeSearch", "LatchkeeModel", "LatchkeeCore"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
