import Foundation

/// CSV 行（DTO，与实体解耦——构建/测试纯函数化）。
struct CollectionCSVRow: Equatable, Sendable {
    var imageID: String
    var partIDRaw: String
    var physicalSampleID: String
    var vehicleModelCode: String
    var viewAngle: String
    var lightingCondition: String
    var batchID: String
    var capturedAt: Date
    var imagePath: String
    var qualityRaw: String
    var sharpnessScore: Double
    var sha256Hex: String
    var sourceRaw: String
    var isDuplicate: Bool

    /// 全字段初始化（测试与构建用；自定义 init 会抑制成员级构造器，故显式声明）
    init(
        imageID: String, partIDRaw: String, physicalSampleID: String, vehicleModelCode: String,
        viewAngle: String, lightingCondition: String, batchID: String, capturedAt: Date,
        imagePath: String, qualityRaw: String, sharpnessScore: Double, sha256Hex: String,
        sourceRaw: String, isDuplicate: Bool
    ) {
        self.imageID = imageID
        self.partIDRaw = partIDRaw
        self.physicalSampleID = physicalSampleID
        self.vehicleModelCode = vehicleModelCode
        self.viewAngle = viewAngle
        self.lightingCondition = lightingCondition
        self.batchID = batchID
        self.capturedAt = capturedAt
        self.imagePath = imagePath
        self.qualityRaw = qualityRaw
        self.sharpnessScore = sharpnessScore
        self.sha256Hex = sha256Hex
        self.sourceRaw = sourceRaw
        self.isDuplicate = isDuplicate
    }

    /// 实体 → CSV 行（@MainActor：@Model 实体访问）
    @MainActor
    init(entity: CaptureImageEntity) {
        imageID = entity.imageID
        partIDRaw = entity.partIDRaw
        physicalSampleID = entity.physicalSampleID
        vehicleModelCode = entity.vehicleModelCode
        viewAngle = entity.viewAngleRaw
        lightingCondition = entity.lightingConditionRaw
        batchID = entity.batchID
        capturedAt = entity.capturedAt
        imagePath = entity.imageRelativePath
        qualityRaw = entity.qualityRaw
        sharpnessScore = entity.sharpnessScore
        sha256Hex = entity.sha256Hex
        sourceRaw = entity.sourceRaw
        isDuplicate = entity.isDuplicate
    }
}

/// 元数据 CSV 构建（纯函数）。
/// 规范：UTF-8 **带 BOM**（Excel 中文兼容）、CRLF 行尾、RFC4180 转义
/// （含逗号/双引号/换行的字段以双引号包裹、内部双引号翻倍）。
enum MetadataCSVBuilder {
    /// 必需 10 字段（顺序固定，训练侧依赖此契约）
    static let requiredColumns = [
        "image_id", "part_id", "physical_sample_id", "vehicle_model",
        "view_angle", "lighting_condition", "capture_batch", "captured_at",
        "image_path", "image_quality_status"
    ]
    /// 扩展字段（附加信息：清晰度/哈希/来源/重复标记）
    static let extendedColumns = ["sharpness_score", "sha256", "source", "is_duplicate"]

    static var allColumns: [String] { requiredColumns + extendedColumns }

    /// UTF-8 BOM 字节
    static let bom: [UInt8] = [0xEF, 0xBB, 0xBF]

    static func build(rows: [CollectionCSVRow], capturedAtFormat: String = "yyyy-MM-dd'T'HH:mm:ss'Z'") -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")

        var lines: [String] = [allColumns.joined(separator: ",")]
        for row in rows {
            let fields = [
                row.imageID,
                row.partIDRaw,
                row.physicalSampleID,
                row.vehicleModelCode,
                row.viewAngle,
                row.lightingCondition,
                row.batchID,
                formatter.string(from: row.capturedAt),
                row.imagePath,
                row.qualityRaw,
                String(format: "%.0f", row.sharpnessScore),
                row.sha256Hex,
                row.sourceRaw,
                row.isDuplicate ? "true" : "false"
            ]
            lines.append(fields.map(escape).joined(separator: ","))
        }
        let body = lines.joined(separator: "\r\n") + "\r\n"
        var data = Data(bom)
        data.append(Data(body.utf8))
        return data
    }

    /// 字段转义：含逗号/双引号/换行 → 双引号包裹 + 内部引号翻倍
    static func escape(_ field: String) -> String {
        if field.contains(",") || field.contains("\"")
            || field.contains("\n") || field.contains("\r\n") || field.contains("\r") {
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return field
    }

    /// 解析 CSV 为行（最小 RFC4180 状态机，正确处理引号内逗号/换行）。
    /// 注意：必须先整体解码为 UTF-8 字符串再做**字符级**状态机——
    /// 按字节解析会把多字节中文拆碎。
    static func parseRows(from data: Data) -> [[String]] {
        var bytes = [UInt8](data)
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            bytes.removeFirst(3)
        }
        guard let text = String(bytes: bytes, encoding: .utf8) else { return [] }
        let characters = Array(text)

        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var index = 0
        while index < characters.count {
            let char = characters[index]
            if inQuotes {
                if char == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        field.append("\"")
                        index += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(char)
                }
            } else {
                switch char {
                case "\"":
                    inQuotes = true
                case ",":
                    row.append(field)
                    field = ""
                case "\r\n":
                    // Swift 将 CRLF 视为单一字素簇（UAX#29），必须先于 "\r" 匹配
                    row.append(field)
                    rows.append(row)
                    row = []
                    field = ""
                case "\r":
                    row.append(field)
                    rows.append(row)
                    row = []
                    field = ""
                    if index + 1 < characters.count, characters[index + 1] == "\n" {
                        index += 1
                    }
                case "\n":
                    row.append(field)
                    rows.append(row)
                    row = []
                    field = ""
                default:
                    field.append(char)
                }
            }
            index += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    /// 数据行数（不含表头）
    static func dataRowCount(from data: Data) -> Int {
        max(parseRows(from: data).count - 1, 0)
    }
}
