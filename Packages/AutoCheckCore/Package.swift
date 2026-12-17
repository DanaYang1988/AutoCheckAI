// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AutoCheckCore",
    // 平台约束只在 Apple 平台生效；Windows 上可正常 swift build / swift test
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "AutoCheckCore", targets: ["AutoCheckCore"])
    ],
    targets: [
        .target(name: "AutoCheckCore"),
        .testTarget(name: "AutoCheckCoreTests", dependencies: ["AutoCheckCore"])
    ],
    swiftLanguageModes: [.v6]
)
