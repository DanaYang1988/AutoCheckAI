import Foundation

/// 单条检测问题。messageKey 为本地化 key（App 层映射中英双语文案），
/// 默认 "issue.<kind>"，可自定义以区分同 kind 的不同语境。
public struct InspectionIssue: Codable, Hashable, Sendable {
    public var kind: ViolationKind
    public var partID: PartID
    /// error → 裁决 ng；warning → 裁决 review
    public var severity: Severity
    public var messageKey: String

    public init(
        kind: ViolationKind,
        partID: PartID,
        severity: Severity,
        messageKey: String? = nil
    ) {
        self.kind = kind
        self.partID = partID
        self.severity = severity
        self.messageKey = messageKey ?? "issue.\(kind.rawValue)"
    }
}

/// 一次检测的完整结论（快照结构，落库与历史页渲染都基于它）。
public struct InspectionResult: Codable, Hashable, Sendable {
    public var inspectionID: UUID
    /// 最终裁决：ok / review（需复核）/ ng
    public var verdict: InspectionVerdict
    public var issues: [InspectionIssue]
    /// PartID.rawValue → 可信实检数量（zone 内）
    public var counts: [String: Int]
    /// 识别层原始检测快照（含检测框，供结果页叠加渲染）
    public var detections: [PartDetection]
    public var vehicleModelCode: String
    public var ruleSetVersion: String
    public var modelVersion: String
    /// 演示模式标记：贯穿结果页横幅与历史记录"演示"章
    public var isDemo: Bool
    public var inspectedAt: Date

    public init(
        inspectionID: UUID = UUID(),
        verdict: InspectionVerdict,
        issues: [InspectionIssue],
        counts: [String: Int],
        detections: [PartDetection],
        vehicleModelCode: String,
        ruleSetVersion: String,
        modelVersion: String,
        isDemo: Bool,
        inspectedAt: Date = Date()
    ) {
        self.inspectionID = inspectionID
        self.verdict = verdict
        self.issues = issues
        self.counts = counts
        self.detections = detections
        self.vehicleModelCode = vehicleModelCode
        self.ruleSetVersion = ruleSetVersion
        self.modelVersion = modelVersion
        self.isDemo = isDemo
        self.inspectedAt = inspectedAt
    }

    /// 低置信问题（存在即裁决封顶 review 的硬保证依据）
    public var lowConfidenceIssues: [InspectionIssue] {
        issues.filter { $0.kind == .lowConfidence }
    }
}
