// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SoftwareMigrator",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "MigratorCore", targets: ["MigratorCore"]),
        .executable(name: "SoftwareMigrator", targets: ["SoftwareMigrator"]),
    ],
    targets: [
        .target(name: "MigratorCore"),
        .executableTarget(name: "SoftwareMigrator", dependencies: ["MigratorCore"]),
        .testTarget(
            name: "MigratorCoreTests",
            dependencies: ["MigratorCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
