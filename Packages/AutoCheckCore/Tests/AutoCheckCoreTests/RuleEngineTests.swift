import Foundation
import Testing
@testable import AutoCheckCore

/// 判定矩阵逐行验证（与 Docs/rule-engine.md 对应）。
struct RuleEngineTests {
    private let engine = DefaultRuleEngine()
    private let config = RuleEngineConfig.standard
    private let inspectedAt = Date(timeIntervalSince1970: 1_700_000_000)

    private func evaluate(
        _ detections: [PartDetection],
        ruleSet: AssemblyRuleSet,
        config: RuleEngineConfig = RuleEngineConfig.standard
    ) -> InspectionResult {
        engine.evaluate(
            batch: TestFixtures.makeBatch(detections),
            ruleSet: ruleSet,
            config: config,
            inspectedAt: inspectedAt
        )
    }

    // MARK: - 通过

    @Test func allPresentTrustedIsOK() {
        let result = evaluate(TestFixtures.allGoodDetections(), ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.ok)
        #expect(result.issues.isEmpty)
        #expect(result.counts["BJ7-CLIP"] == 2)
        #expect(result.counts["BJ7-HINGE-L"] == 1)
    }

    // MARK: - 漏装 vs 未检测到（锚点机制）

    @Test func missingWithAnchorIsNG() {
        // 铰链L缺失，但传感器在A区（锚点成立，画面可看清）→ 真漏装
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.hingeL }
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.ng)
        let missing = TestFixtures.issues(of: .missing, for: TestFixtures.hingeL, in: result)
        #expect(missing.count == 1 && missing[0].severity == Severity.error)
    }

    @Test func absentWithoutAnchorIsNotDetected() {
        // 铰链L缺失且A区无其他可信零件（锚点不成立）→ 诚实输出"未检测到"，复核
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.hingeL || $0.partID == TestFixtures.sensor }
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.review)
        let notDetected = TestFixtures.issues(of: .notDetected, for: TestFixtures.hingeL, in: result)
        #expect(notDetected.count == 1 && notDetected[0].severity == Severity.warning)
    }

    @Test func absentInSingleExpectationIsNotDetected() {
        // 单期望规则集、空检测批：没有任何锚点 → 未检测到
        let result = evaluate([], ruleSet: TestFixtures.hingeLOnlyRuleSet())
        #expect(result.verdict == InspectionVerdict.review)
        #expect(TestFixtures.issues(of: .notDetected, for: TestFixtures.hingeL, in: result).count == 1)
    }

    @Test func anchorThresholdIsRespected() {
        // 传感器置信度 0.86：默认锚点阈值 0.85 → 漏装；提高到 0.95 → 未检测到
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.hingeL }
        detections.removeAll { $0.partID == TestFixtures.sensor }
        detections.append(TestFixtures.detection(
            TestFixtures.sensor,
            confidence: 0.86,
            box: BoundingBox(x: 0.1, y: 0.6, width: 0.2, height: 0.2),
            orientation: Orientation(rollDegrees: 5)
        ))

        let withDefault = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(withDefault.verdict == InspectionVerdict.ng)

        let strictConfig = RuleEngineConfig(anchorConfidenceForAbsence: 0.95)
        let withStrict = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet(), config: strictConfig)
        #expect(withStrict.verdict == InspectionVerdict.review)
        #expect(TestFixtures.issues(of: .notDetected, for: TestFixtures.hingeL, in: withStrict).count == 1)
    }

    // MARK: - 遮挡

    @Test func occludedPartIsReviewNotMissing() {
        // 铰链L被遮挡：不判漏装，给遮挡问题复核
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.hingeL }
        detections.append(TestFixtures.detection(
            TestFixtures.hingeL,
            confidence: 0.95,
            box: BoundingBox(x: 0.15, y: 0.3, width: 0.2, height: 0.2),
            occlusion: .occluded
        ))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.review)
        #expect(TestFixtures.issues(of: .occluded, for: TestFixtures.hingeL, in: result).count == 1)
        #expect(TestFixtures.issues(of: .missing, for: TestFixtures.hingeL, in: result).isEmpty)
    }

    // MARK: - 数量

    @Test func insufficientCountIsNG() {
        // 卡扣应有 2 个，只检出 1 个 → 少装
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.clip }
        detections.append(TestFixtures.detection(TestFixtures.clip, box: BoundingBox(x: 0.4, y: 0.1, width: 0.05, height: 0.05)))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.ng)
        let issue = TestFixtures.issues(of: .insufficientCount, for: TestFixtures.clip, in: result)
        #expect(issue.count == 1 && issue[0].severity == Severity.error)
    }

    @Test func excessCountIsNG() {
        var detections = TestFixtures.allGoodDetections()
        detections.append(TestFixtures.detection(TestFixtures.clip, box: BoundingBox(x: 0.5, y: 0.2, width: 0.05, height: 0.05)))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.ng)
        #expect(TestFixtures.issues(of: .excessCount, for: TestFixtures.clip, in: result).count == 1)
    }

    // MARK: - 错装 / 外来件

    @Test func trustedForeignInZoneIsWrongPartNG() {
        // 未知零件出现在A区（可信）→ 错装
        var detections = TestFixtures.allGoodDetections()
        detections.append(TestFixtures.detection(TestFixtures.foreign, box: BoundingBox(x: 0.2, y: 0.3, width: 0.1, height: 0.1)))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.ng)
        let issue = TestFixtures.issues(of: .wrongPart, for: TestFixtures.foreign, in: result)
        #expect(issue.count == 1 && issue[0].severity == Severity.error)
    }

    @Test func suspiciousForeignInZoneIsWrongPartReview() {
        var detections = TestFixtures.allGoodDetections()
        detections.append(TestFixtures.detection(TestFixtures.foreign, confidence: 0.7, box: BoundingBox(x: 0.2, y: 0.3, width: 0.1, height: 0.1)))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.review)
        let issue = TestFixtures.issues(of: .wrongPart, for: TestFixtures.foreign, in: result)
        #expect(issue.count == 1 && issue[0].severity == Severity.warning)
    }

    @Test func foreignOutsideAllZonesIsExtraPart() {
        // 单期望规则集（仅A区）：未知零件在A区之外 → 多装异物
        let detections = [
            TestFixtures.detection(TestFixtures.hingeL, box: BoundingBox(x: 0.15, y: 0.3, width: 0.2, height: 0.2)),
            TestFixtures.detection(TestFixtures.foreign, box: BoundingBox(x: 0.7, y: 0.3, width: 0.1, height: 0.1))
        ]
        let result = evaluate(detections, ruleSet: TestFixtures.hingeLOnlyRuleSet())
        #expect(result.verdict == InspectionVerdict.ng)
        let issue = TestFixtures.issues(of: .extraPart, for: TestFixtures.foreign, in: result)
        #expect(issue.count == 1 && issue[0].severity == Severity.error)
    }

    @Test func subReviewForeignIsIgnored() {
        // 置信度 0.5 的未知零件：未形成有效检测，不产生问题
        var detections = TestFixtures.allGoodDetections()
        detections.append(TestFixtures.detection(TestFixtures.foreign, confidence: 0.5, box: BoundingBox(x: 0.2, y: 0.3, width: 0.1, height: 0.1)))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.ok)
    }

    // MARK: - 相似件

    @Test func similarPartIsReviewNeverNG() {
        // 铰链R出现在A区、铰链L缺失：疑似相似件错装 → 复核，绝不 NG
        let detections = [
            TestFixtures.detection(TestFixtures.hingeR, box: BoundingBox(x: 0.15, y: 0.3, width: 0.2, height: 0.2))
        ]
        let result = evaluate(detections, ruleSet: TestFixtures.hingeLOnlyRuleSet())
        #expect(result.verdict == InspectionVerdict.review)
        let similar = TestFixtures.issues(of: .similarPart, for: TestFixtures.hingeL, in: result)
        #expect(similar.count == 1 && similar[0].severity == Severity.warning)
        // 不产生缺失类问题（相似件解释了"没看到铰链L"）
        #expect(TestFixtures.issues(of: .missing, for: TestFixtures.hingeL, in: result).isEmpty)
        #expect(TestFixtures.issues(of: .notDetected, for: TestFixtures.hingeL, in: result).isEmpty)
    }

    @Test func similarPartWithPrimaryElsewhereIsHandledByItsOwnExpectation() {
        // 铰链L与铰链R都在各自位置（R 也有自己的期望条目）→ 全部通过，不重复报告。
        // 使用铰链对规则集（避免完整规则集中 clip/sensor 缺失引入无关问题）
        let detections = [
            TestFixtures.detection(TestFixtures.hingeL, box: BoundingBox(x: 0.15, y: 0.3, width: 0.2, height: 0.2)),
            TestFixtures.detection(TestFixtures.hingeR, box: BoundingBox(x: 0.65, y: 0.3, width: 0.2, height: 0.2))
        ]
        let result = evaluate(detections, ruleSet: TestFixtures.hingePairRuleSet())
        #expect(result.issues.isEmpty)
        #expect(result.verdict == InspectionVerdict.ok)
    }

    @Test func misplacedExpectedPartIsPositionDeviation() {
        // 铰链R被装到A区（R 在 B 区被期望）：
        // - R 自身期望条目产生位置偏移 + 未检测到（B 区没有它）
        // - L 有可信 primary 在 zone 内，不产生 similarPart（相似命中由 R 自己处理）
        let detections = [
            TestFixtures.detection(TestFixtures.hingeL, box: BoundingBox(x: 0.3, y: 0.6, width: 0.2, height: 0.2)),
            TestFixtures.detection(TestFixtures.hingeR, box: BoundingBox(x: 0.15, y: 0.3, width: 0.2, height: 0.2))
        ]
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        let positionIssues = TestFixtures.issues(of: .positionDeviation, for: TestFixtures.hingeR, in: result)
        #expect(!positionIssues.isEmpty)
        #expect(TestFixtures.issues(of: .notDetected, for: TestFixtures.hingeR, in: result).count == 1)
        #expect(TestFixtures.issues(of: .similarPart, for: TestFixtures.hingeL, in: result).isEmpty)
    }

    // MARK: - 位置

    @Test func slightPositionOffsetIsReview() {
        // 铰链L中心出A区但与A区有重叠 → 轻微偏移 warning
        let detections = [
            TestFixtures.detection(TestFixtures.hingeL, box: BoundingBox(x: 0.45, y: 0.3, width: 0.2, height: 0.2))
        ]
        let result = evaluate(detections, ruleSet: TestFixtures.hingeLOnlyRuleSet())
        let issues = TestFixtures.issues(of: .positionDeviation, for: TestFixtures.hingeL, in: result)
        #expect(issues.count == 1 && issues[0].severity == Severity.warning)
        #expect(result.verdict == InspectionVerdict.review)
    }

    @Test func severePositionOffsetIsNG() {
        // 铰链L完全在A区之外（无交集）→ 严重偏移 error
        let detections = [
            TestFixtures.detection(TestFixtures.hingeL, box: BoundingBox(x: 0.75, y: 0.3, width: 0.2, height: 0.2))
        ]
        let result = evaluate(detections, ruleSet: TestFixtures.hingeLOnlyRuleSet())
        let issues = TestFixtures.issues(of: .positionDeviation, for: TestFixtures.hingeL, in: result)
        #expect(issues.count == 1 && issues[0].severity == Severity.error)
        #expect(result.verdict == InspectionVerdict.ng)
    }

    // MARK: - 方向

    @Test func flippedOrientationIsNG() {
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.sensor }
        detections.append(TestFixtures.detection(
            TestFixtures.sensor,
            box: BoundingBox(x: 0.1, y: 0.6, width: 0.2, height: 0.2),
            orientation: Orientation(rollDegrees: 0, isFlipped: true)
        ))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.ng)
        #expect(TestFixtures.issues(of: .orientationError, for: TestFixtures.sensor, in: result).count == 1)
    }

    @Test func rotatedOrientationIsNG() {
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.sensor }
        detections.append(TestFixtures.detection(
            TestFixtures.sensor,
            box: BoundingBox(x: 0.1, y: 0.6, width: 0.2, height: 0.2),
            orientation: Orientation(rollDegrees: 180)
        ))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.ng)
    }

    @Test func rotationWithinToleranceIsOK() {
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.sensor }
        detections.append(TestFixtures.detection(
            TestFixtures.sensor,
            box: BoundingBox(x: 0.1, y: 0.6, width: 0.2, height: 0.2),
            orientation: Orientation(rollDegrees: 10)
        ))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.ok)
    }

    @Test func missingOrientationInfoIsReview() {
        // 要求查方向但模型未输出 orientation → 方向信息缺失 → 复核
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.sensor }
        detections.append(TestFixtures.detection(
            TestFixtures.sensor,
            box: BoundingBox(x: 0.1, y: 0.6, width: 0.2, height: 0.2),
            orientation: nil
        ))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.review)
        #expect(TestFixtures.issues(of: .lowConfidence, for: TestFixtures.sensor, in: result).count >= 1)
        #expect(TestFixtures.issues(of: .orientationError, for: TestFixtures.sensor, in: result).isEmpty)
    }

    // MARK: - 低置信封顶（硬保证）

    @Test func lowConfidenceCapsVerdictAtReview() {
        // 全部零件都在，但铰链L置信度 0.7 → 即便其余全过也必须是 review
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.hingeL }
        detections.append(TestFixtures.detection(
            TestFixtures.hingeL,
            confidence: 0.7,
            box: BoundingBox(x: 0.15, y: 0.3, width: 0.2, height: 0.2)
        ))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.review)
        #expect(TestFixtures.issues(of: .lowConfidence, for: TestFixtures.hingeL, in: result).count == 1)
        // 低置信存在时绝不误判漏装
        #expect(TestFixtures.issues(of: .missing, for: TestFixtures.hingeL, in: result).isEmpty)
    }

    @Test func subReviewConfidenceIsReviewNotMissing() {
        // 铰链L置信度 0.5（未形成有效检测）：复核，不判漏装
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.hingeL }
        detections.append(TestFixtures.detection(
            TestFixtures.hingeL,
            confidence: 0.5,
            box: BoundingBox(x: 0.15, y: 0.3, width: 0.2, height: 0.2)
        ))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.review)
        #expect(TestFixtures.issues(of: .missing, for: TestFixtures.hingeL, in: result).isEmpty)
    }

    @Test func exactThresholdBoundaryIsTrusted() {
        // 置信度恰为 0.85 → 可信 → OK
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.hingeL }
        detections.append(TestFixtures.detection(
            TestFixtures.hingeL,
            confidence: 0.85,
            box: BoundingBox(x: 0.15, y: 0.3, width: 0.2, height: 0.2)
        ))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.ok)
    }

    @Test func justBelowThresholdIsReview() {
        var detections = TestFixtures.allGoodDetections()
        detections.removeAll { $0.partID == TestFixtures.hingeL }
        detections.append(TestFixtures.detection(
            TestFixtures.hingeL,
            confidence: 0.84999,
            box: BoundingBox(x: 0.15, y: 0.3, width: 0.2, height: 0.2)
        ))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.review)
    }

    // MARK: - 重复检测

    @Test func duplicateDetectionIsExcess() {
        // 铰链L在A区被检出两次 → 多装
        var detections = TestFixtures.allGoodDetections()
        detections.append(TestFixtures.detection(TestFixtures.hingeL, box: BoundingBox(x: 0.2, y: 0.5, width: 0.2, height: 0.2)))
        let result = evaluate(detections, ruleSet: TestFixtures.bj7RuleSet())
        #expect(result.verdict == InspectionVerdict.ng)
        #expect(TestFixtures.issues(of: .excessCount, for: TestFixtures.hingeL, in: result).count == 1)
    }

    // MARK: - zone 匹配模式

    @Test func centerDistanceZoneMode() {
        // 中心距模式：铰链L中心距 zoneA 中心 0.05 → 命中；0.3 → 出 zone
        let config = RuleEngineConfig(zoneMatchMode: .centerDistance, zoneCenterTolerance: 0.1)
        let near = TestFixtures.detection(TestFixtures.hingeL, box: BoundingBox(x: 0.25, y: 0.45, width: 0.1, height: 0.1))
        let okResult = evaluate([near], ruleSet: TestFixtures.hingeLOnlyRuleSet(), config: config)
        #expect(okResult.verdict == InspectionVerdict.ok)

        let far = TestFixtures.detection(TestFixtures.hingeL, box: BoundingBox(x: 0.45, y: 0.7, width: 0.1, height: 0.1))
        let farResult = evaluate([far], ruleSet: TestFixtures.hingeLOnlyRuleSet(), config: config)
        #expect(TestFixtures.issues(of: .positionDeviation, for: TestFixtures.hingeL, in: farResult).count == 1)
    }

    // MARK: - 记录字段

    @Test func resultCarriesVersionAndDemoFields() {
        let batch = DetectionBatch(
            detections: TestFixtures.allGoodDetections(),
            modelVersion: "demo-scripted-1.0.0",
            isDemo: true,
            producedAt: inspectedAt
        )
        let result = engine.evaluate(
            batch: batch,
            ruleSet: TestFixtures.bj7RuleSet(),
            config: config,
            inspectedAt: inspectedAt
        )
        #expect(result.isDemo)
        #expect(result.modelVersion == "demo-scripted-1.0.0")
        #expect(result.ruleSetVersion == "1.0.0")
        #expect(result.vehicleModelCode == "BJ7")
        #expect(result.inspectedAt == inspectedAt)
    }
}
