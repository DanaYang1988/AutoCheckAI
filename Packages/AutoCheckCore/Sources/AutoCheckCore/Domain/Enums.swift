import Foundation

/// 检测最终裁决。
/// - ok：全部通过，可自动放行
/// - review：需要人工复核（低置信度/疑似问题，绝不自动放行）
/// - ng：判定缺陷（漏装/错装/装反等硬错误）
public enum InspectionVerdict: String, Codable, Hashable, Sendable {
    case ok
    case review
    case ng
}

/// 问题类型（与 Docs/rule-engine.md 判定矩阵一一对应）。
public enum ViolationKind: String, Codable, Hashable, Sendable {
    /// 真漏装：期望件缺失且锚点件证明画面可看清
    case missing
    /// 未检测到：期望件缺失但无法排除"没拍到/看不清"，需复核
    case notDetected
    /// 期望件被遮挡
    case occluded
    /// 错装：zone 内出现非期望件
    case wrongPart
    /// 多装异物：非期望件出现在画面全局
    case extraPart
    /// 少装：实检数少于期望数
    case insufficientCount
    /// 多装：实检数多于期望数
    case excessCount
    /// 疑似相似件（永不自动 NG，需人眼确认）
    case similarPart
    /// 安装位置偏差
    case positionDeviation
    /// 安装方向错误（装反/旋转）
    case orientationError
    /// 低置信度（存在即裁决封顶 review）
    case lowConfidence
    /// 图像质量不合格（未进入检测）
    case imageQualityPoor
}

/// 问题严重度。error 级问题 → 裁决 ng；warning 级 → 裁决 review。
public enum Severity: String, Codable, Hashable, Sendable {
    case warning
    case error
}

/// 检测目标的遮挡状态（识别层输出，规则层据此决定是否参与缺失判定）。
public enum OcclusionState: String, Codable, Hashable, Sendable {
    case visible
    case partial
    case occluded
    /// 模型不输出遮挡信息
    case unknown
}
