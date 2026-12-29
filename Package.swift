// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OneFetch",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "OneFetch", swiftSettings: [
            .defaultIsolation(MainActor.self),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault")
        ]),
        .testTarget(name: "OneFetchTests", dependencies: ["OneFetch"])
    ]
)
