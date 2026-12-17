import Foundation

/// 检测记录的版本化 JSON 信封。
///
/// 持久化策略：InspectionResult（含质量门结果）以本信封 JSON 整体快照存入
/// SwiftData 的 resultJSON 字段。历史页直接读快照渲染，规则/模型升级不影响历史记录。
///
/// 前向兼容约定：
/// - 解码时忽略未知字段（JSONDecoder 默认行为），新增字段不破坏旧记录
/// - 未来 schemaVersion 更高时仍尽力解码 result（字段级兼容时旧 App 也能读新记录）
public struct InspectionRecordEnvelope: Codable, Equatable, Sendable {
    /// 当前信封 schema 版本。字段结构变化时递增。
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// 拍摄质量门结果（未跑质量门的记录为 nil）
    public var imageQuality: QualityDecision?
    /// 检测结论快照
    public var result: InspectionResult

    public init(schemaVersion: Int = currentSchemaVersion, imageQuality: QualityDecision? = nil, result: InspectionResult) {
        self.schemaVersion = schemaVersion
        self.imageQuality = imageQuality
        self.result = result
    }

    /// 编码为 JSON（排序键，输出稳定便于 diff/校验）。
    public static func encode(_ envelope: InspectionRecordEnvelope) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(envelope)
    }

    /// 解码信封；schemaVersion 高于当前时尽力解码 result（见上方前向兼容约定）。
    public static func decode(_ data: Data) throws -> InspectionRecordEnvelope {
        try JSONDecoder().decode(InspectionRecordEnvelope.self, from: data)
    }
}
