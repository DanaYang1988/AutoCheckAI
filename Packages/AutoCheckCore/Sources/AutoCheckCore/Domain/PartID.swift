import Foundation

/// 零件标识：以字符串为底层的强类型 ID。
/// 规则集、检测结果、零件库之间统一用 PartID 关联，避免裸字符串误用。
/// JSON 编码为纯字符串（如 "BJ7-HINGE-L"），便于人工编辑规则集文件。
public struct PartID: RawRepresentable, Codable, Hashable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.rawValue = try container.decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }

    public static func < (lhs: PartID, rhs: PartID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
