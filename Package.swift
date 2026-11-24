// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "JokerOfTime",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "JokerOfTime",
            targets: ["JokerOfTime"]
        )
    ],
    targets: [
        .executableTarget(
            name: "JokerOfTime",
            dependencies: ["HelperClient", "AppCore"],
            path: "Sources",
            swiftSettings: [
                .unsafeFlags(["-parse-as-library"])
            ]
        ),
        .target(
            name: "HelperClient",
            path: "HelperClient"
        ),
        .target(
            name: "AppCore",
            dependencies: ["HelperClient"],
            path: "AppCore"
        ),
        .testTarget(
            name: "HelperClientTests",
            dependencies: ["HelperClient"],
            exclude: ["fake-helper.sh"]
        ),
        .testTarget(
            name: "AppCoreTests",
            dependencies: ["AppCore", "HelperClient"]
        )
    ]
)

