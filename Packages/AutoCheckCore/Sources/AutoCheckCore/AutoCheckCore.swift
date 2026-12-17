import Foundation

/// 包级信息与版本常量。
///
/// 边界铁律：本包只允许 import Foundation（Codable/JSON/Date/UUID/Data）
/// 与标准库，禁止 SwiftUI/UIKit/Vision/CoreML/SwiftData/AVFoundation/Accelerate。
/// "Core 可在 Windows 上 swift test 编译通过" 是这条边界的最强校验
/// （详见 Docs/architecture.md）。
public enum AutoCheckCoreInfo {
    public static let version = "0.1.0"
}
