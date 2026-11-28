// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Doppel",
    platforms: [.macOS(.v13)],
    dependencies: [
        // Self-updates: checks a signed appcast attached to each GitHub release.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.6.4"),
    ],
    targets: [
        .executableTarget(
            name: "Doppel",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Doppel",
            linkerSettings: [
                // Sparkle.framework is embedded in Doppel.app/Contents/Frameworks.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        )
    ]
)
