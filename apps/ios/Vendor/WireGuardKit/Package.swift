// swift-tools-version:5.9
// WireGuardKit from wireguard-apple (see VERSION, COPYING), with wireguard-go prebuilt by
// `make ios-wg` instead of the upstream Xcode build target, so normal builds need no Go.
import PackageDescription

let package = Package(
    name: "WireGuardKit",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "WireGuardKit", targets: ["WireGuardKit"]),
    ],
    targets: [
        .target(name: "WireGuardKit", dependencies: ["WireGuardKitGo", "WireGuardKitC"]),
        .target(name: "WireGuardKitC", publicHeadersPath: "."),
        .binaryTarget(name: "WireGuardKitGo", path: "WireGuardKitGo.xcframework"),
    ]
)
