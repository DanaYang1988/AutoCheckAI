import Foundation
@testable import AutoCheckCore

/// 测试共用夹具：BJ7 示例车型规则集与检测构造辅助。
enum TestFixtures {
    // 零件
    static let hingeL = PartID("BJ7-HINGE-L")
    static let hingeR = PartID("BJ7-HINGE-R")
    static let clip = PartID("BJ7-CLIP")
    static let sensor = PartID("BJ7-SENSOR")
    static let foreign = PartID("X-UNKNOWN")

    // zone（归一化）
    static let zoneA = BoundingBox(x: 0, y: 0, width: 0.5, height: 1)
    static let zoneB = BoundingBox(x: 0.5, y: 0, width: 0.5, height: 1)
    static let sensorZone = BoundingBox(x: 0.05, y: 0.55, width: 0.4, height: 0.4)

    /// 完整规则集：铰链L(A区) + 铰链R(B区) + 卡扣×2(不限位) + 传感器(需方向检查)
    static func bj7RuleSet() -> AssemblyRuleSet {
        AssemblyRuleSet(
            version: "1.0.0",
            vehicleModelCode: "BJ7",
            expectations: [
                PartExpectation(partID: hingeL, zone: zoneA, similarPartIDs: [hingeR]),
                PartExpectation(partID: hingeR, zone: zoneB, similarPartIDs: [hingeL]),
                PartExpectation(partID: clip, requiredCount: 2),
                PartExpectation(
                    partID: sensor,
                    zone: sensorZone,
                    requiresOrientationCheck: true,
                    orientationToleranceDegrees: 15
                )
            ]
        )
    }

    /// 仅铰链L（A区，相似件为铰链R）的单期望规则集，用于隔离测试
    static func hingeLOnlyRuleSet() -> AssemblyRuleSet {
        AssemblyRuleSet(
            version: "1.0.0",
            vehicleModelCode: "BJ7",
            expectations: [
                PartExpectation(partID: hingeL, zone: zoneA, similarPartIDs: [hingeR])
            ]
        )
    }

    /// 铰链L（A区，相似件为铰链R）+ 铰链R（不限位），用于"相似件在别处被期望"的场景
    static func hingePairRuleSet() -> AssemblyRuleSet {
        AssemblyRuleSet(
            version: "1.0.0",
            vehicleModelCode: "BJ7",
            expectations: [
                PartExpectation(partID: hingeL, zone: zoneA, similarPartIDs: [hingeR]),
                PartExpectation(partID: hingeR)
            ]
        )
    }

    /// 构造检测（默认可信置信度 0.95）
    static func detection(
        _ partID: PartID,
        confidence: Double = 0.95,
        box: BoundingBox,
        occlusion: OcclusionState = .visible,
        orientation: Orientation? = nil
    ) -> PartDetection {
        PartDetection(
            partID: partID,
            confidence: confidence,
            box: box,
            occlusion: occlusion,
            orientation: orientation,
            modelVersion: "test-1.0.0"
        )
    }

    /// "全部正确"的检测批：每件都在位且可信。
    /// 注意：clip 无 zone，但框刻意放在 B 区（x ≥ 0.5），
    /// 避免误成为 A 区锚点、干扰"漏装 vs 未检测到"类测试。
    static func allGoodDetections() -> [PartDetection] {
        [
            detection(hingeL, box: BoundingBox(x: 0.15, y: 0.3, width: 0.2, height: 0.2)),
            detection(hingeR, box: BoundingBox(x: 0.65, y: 0.3, width: 0.2, height: 0.2)),
            detection(clip, box: BoundingBox(x: 0.75, y: 0.1, width: 0.05, height: 0.05)),
            detection(clip, box: BoundingBox(x: 0.8, y: 0.15, width: 0.05, height: 0.05)),
            detection(sensor, box: BoundingBox(x: 0.1, y: 0.6, width: 0.2, height: 0.2), orientation: Orientation(rollDegrees: 5))
        ]
    }

    static func makeBatch(_ detections: [PartDetection], isDemo: Bool = false) -> DetectionBatch {
        DetectionBatch(detections: detections, modelVersion: "test-1.0.0", isDemo: isDemo)
    }

    /// 提取某个零件的全部问题（忽略顺序）
    static func issues(of kind: ViolationKind, for partID: PartID, in result: InspectionResult) -> [InspectionIssue] {
        result.issues.filter { $0.kind == kind && $0.partID == partID }
    }
}
