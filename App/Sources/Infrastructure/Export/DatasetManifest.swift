import Foundation

/// 数据集清单 manifest.json（Codable 契约，训练侧按此解析）。
struct DatasetManifest: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    /// 数据集类型（完整性检查按类型执行不同规则）
    enum Kind: String, Codable, Sendable {
        /// 正式训练集：仅可导出图片（质量达标+来源合规+非重复）
        case training
        /// 质量分析集：仅不合格图片
        case qualityAnalysis
        /// 全量（非训练用途，如人工抽检）
        case full
    }

    struct ImageEntry: Codable, Equatable, Sendable {
        var imageID: String
        var sha256Hex: String
        var fileSizeBytes: Int
        /// 导出包内相对路径："images/{imageID}.jpg"
        var relativePath: String
        /// 来源记录（device/imported；出现其他值视为不可信来源）
        var sourceRaw: String
        /// 相册导入来源的用户确认位
        var sourceConfirmed: Bool
        var qualityRaw: String
        var isDuplicate: Bool
    }

    var schemaVersion: Int
    var datasetID: String
    var kind: Kind
    /// ISO8601 UTC
    var exportTimestamp: String
    var vehicleModel: String
    var totalImages: Int
    var passCount: Int
    var failCount: Int
    var entries: [ImageEntry]

    static func encode(_ manifest: DatasetManifest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(manifest)
    }

    static func decode(_ data: Data) throws -> DatasetManifest {
        try JSONDecoder().decode(DatasetManifest.self, from: data)
    }

    /// 计数一致性（totalImages == entries.count 且 pass/fail 与条目吻合）
    var countsConsistent: Bool {
        totalImages == entries.count
            && passCount == entries.filter { $0.qualityRaw == "pass" }.count
            && failCount == entries.filter { $0.qualityRaw != "pass" }.count
    }
}
