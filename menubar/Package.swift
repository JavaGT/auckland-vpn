// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AucklandVPN",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AucklandVPN", targets: ["AucklandVPN"]),
    ],
    targets: [
        .target(
            name: "VPNCore",
            path: "Sources/VPNCore"
        ),
        .executableTarget(
            name: "AucklandVPN",
            dependencies: ["VPNCore"],
            path: "Sources/AucklandVPN"
        ),
        .executableTarget(
            name: "SelfTest",
            dependencies: ["VPNCore"],
            path: "Sources/SelfTest"
        ),
    ]
)
