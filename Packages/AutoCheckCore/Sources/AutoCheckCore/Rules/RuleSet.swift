import Foundation

/// 期望件条目：某车型规则集中对一个零件的安装要求。
public struct PartExpectation: Codable, Hashable, Sendable {
    public var partID: PartID
    /// 期望安装数量（通常 1；对称件 2）
    public var requiredCount: Int
    /// 期望安装区域（归一化坐标）。nil = 不限位置
    public var zone: BoundingBox?
    /// 易混淆相似件清单（双向维护：A 的清单含 B，则 B 的清单也应含 A，由 RuleSetValidator 校验）
    public var similarPartIDs: Set<PartID>
    /// 是否需要方向检查
    public var requiresOrientationCheck: Bool
    /// 方向容差（度），超出即判装反
    public var orientationToleranceDegrees: Double

    public init(
        partID: PartID,
        requiredCount: Int = 1,
        zone: BoundingBox? = nil,
        similarPartIDs: Set<PartID> = [],
        requiresOrientationCheck: Bool = false,
        orientationToleranceDegrees: Double = 15
    ) {
        self.partID = partID
        self.requiredCount = requiredCount
        self.zone = zone
        self.similarPartIDs = similarPartIDs
        self.requiresOrientationCheck = requiresOrientationCheck
        self.orientationToleranceDegrees = orientationToleranceDegrees
    }
}

/// 装配规则集：某车型某个版本的完整期望清单。
/// 以 JSON 资源随包分发（App/Sources/Resources/SeedData/rulesets/），
/// 每条检测记录携带 ruleSetVersion 保证可追溯。
public struct AssemblyRuleSet: Codable, Hashable, Sendable {
    /// 语义版本，如 "1.0.0"
    public var version: String
    public var vehicleModelCode: String
    public var expectations: [PartExpectation]

    public init(version: String, vehicleModelCode: String, expectations: [PartExpectation]) {
        self.version = version
        self.vehicleModelCode = vehicleModelCode
        self.expectations = expectations
    }
}

/// 规则引擎阈值配置。随规则集一起分发与留痕（阈值属于规则版本的一部分）。
public struct RuleEngineConfig: Codable, Hashable, Sendable {
    /// zone 匹配模式：
    /// - containment（默认）：检测框中心点落在期望区域内即算命中。
    ///   小零件装在大区域内时 IoU 必然偏小，故不用 IoU 做默认。
    /// - centerDistance：检测框中心距 zone 中心 ≤ zoneCenterTolerance
    /// - iou：IoU ≥ zoneIoUMinimum（适合区域与零件尺寸相近的紧凑场景）
    public enum ZoneMatchMode: String, Codable, Sendable {
        case containment
        case centerDistance
        case iou
    }

    /// 可信阈值：≥ 此值可参与自动 OK
    public var okConfidenceThreshold: Double
    /// 复核阈值：[reviewThreshold, okThreshold) 为低置信，强制复核；低于此值不计入有效检测
    public var reviewConfidenceThreshold: Double
    public var zoneMatchMode: ZoneMatchMode
    public var zoneIoUMinimum: Double
    public var zoneCenterTolerance: Double
    /// 判定"真漏装"所需的锚点件置信度
    public var anchorConfidenceForAbsence: Double

    public init(
        okConfidenceThreshold: Double = 0.85,
        reviewConfidenceThreshold: Double = 0.60,
        zoneMatchMode: ZoneMatchMode = .containment,
        zoneIoUMinimum: Double = 0.30,
        zoneCenterTolerance: Double = 0.10,
        anchorConfidenceForAbsence: Double = 0.85
    ) {
        self.okConfidenceThreshold = okConfidenceThreshold
        self.reviewConfidenceThreshold = reviewConfidenceThreshold
        self.zoneMatchMode = zoneMatchMode
        self.zoneIoUMinimum = zoneIoUMinimum
        self.zoneCenterTolerance = zoneCenterTolerance
        self.anchorConfidenceForAbsence = anchorConfidenceForAbsence
    }

    /// 标准配置（初始阈值，待真机标定，见 Docs/device-verification-checklist.md）
    public static let standard = RuleEngineConfig()
}
