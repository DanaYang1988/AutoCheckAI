// swift-tools-version:6.0
import PackageDescription

// 独立 CLI 包：避免可执行 target 混入 AutoCheckCore 库包
// （iOS App 依赖 Core 库包时，Xcode 会构建整个包，可执行 target 会因 iOS 目标不可用而报错）。
let package = Package(
    name: "AutoCheckCLI",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(path: "../AutoCheckCore")
    ],
    targets: [
        .executableTarget(
            name: "AutoCheckCLI",
            dependencies: [
                .product(name: "AutoCheckCore", package: "AutoCheckCore")
            ]
        )
    ],
    swiftLanguageModes: [.v6]
)
