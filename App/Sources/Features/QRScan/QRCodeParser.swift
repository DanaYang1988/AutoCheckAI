import Foundation

/// 二维码内容解析（纯函数，CI 可测）。
///
/// 内容约定（协议第 6 条，两种格式都支持）：
/// 1. 纯零件号：`T15-8400020` → 匹配零件库 PartID
/// 2. JSON：`{"model":"T15","part_id":"T15-8400020"}` → 精确匹配车型+零件
enum QRCodeParser {
    enum MatchResult: Equatable, Sendable {
        /// 识别成功：车型代号 + 零件号
        case matched(modelCode: String, partID: String)
        /// 内容可读但零件不在零件库
        case unknownPart(String)
        /// 内容无法解析
        case invalid(String)
        /// JSON 中的型号与零件库归属不一致
        case modelMismatch(modelCode: String, partID: String)
    }

    /// - Parameters:
    ///   - content: 二维码原始内容
    ///   - knownParts: partIDRaw → 所属车型代号（从零件库构建）
    static func parse(_ content: String, knownParts: [String: String]) -> MatchResult {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .invalid("空内容") }

        if trimmed.hasPrefix("{") {
            return parseJSON(trimmed, knownParts: knownParts)
        }
        // 纯零件号格式
        if let modelCode = knownParts[trimmed] {
            return .matched(modelCode: modelCode, partID: trimmed)
        }
        return .unknownPart(trimmed)
    }

    private static func parseJSON(_ text: String, knownParts: [String: String]) -> MatchResult {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let partID = object["part_id"] as? String else {
            return .invalid("JSON 格式无效")
        }
        let modelCode = object["model"] as? String
        guard let expectedModel = knownParts[partID] else {
            return .unknownPart(partID)
        }
        if let modelCode, modelCode != expectedModel {
            return .modelMismatch(modelCode: modelCode, partID: partID)
        }
        return .matched(modelCode: expectedModel, partID: partID)
    }
}
