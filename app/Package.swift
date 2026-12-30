// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Bax",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.6")
    ],
    targets: [
        .executableTarget(
            name: "Bax",
            dependencies: ["SwiftTerm"],
            path: "Sources/Bax",
            swiftSettings: [.swiftLanguageMode(.v5), .defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "BaxTests",
            dependencies: ["Bax"],
            path: "Tests/BaxTests",
            swiftSettings: [.swiftLanguageMode(.v5), .defaultIsolation(MainActor.self)]
        ),
    ]
)
