import Testing
@testable import AutoCheckCore

/// 演示检测器：确定性 + 诚实性（isDemo 恒真、demo- 前缀版本号）+ 8 场景行为。
struct DemoDeterminismTests {
    private let image = ImageInput(pixels: GrayImageBuffer(width: 640, height: 480, fill: 128))
    private let ruleSet = TestFixtures.bj7RuleSet()

    private func detections(scenario: ScriptedScenario, seed: UInt64 = 0xACED) async throws -> DetectionBatch {
        let service = ScriptedDemoDetectionService(ruleSet: ruleSet, scenario: scenario, seed: seed)
        return try await service.detect(image: image)
    }

    // MARK: - 确定性

    @Test func sameSeedSameScenarioProducesIdenticalDetections() async throws {
        let a = try await detections(scenario: .normal)
        let b = try await detections(scenario: .normal)
        #expect(a.detections == b.detections) // 含确定性 UUID、框、置信度逐字段相等
        #expect(a.modelVersion == b.modelVersion)
    }

    @Test func differentSeedsProduceDifferentJitter() async throws {
        let a = try await detections(scenario: .normal, seed: 1)
        let b = try await detections(scenario: .normal, seed: 2)
        #expect(a.detections != b.detections)
    }

    // MARK: - 诚实性标记

    @Test func batchIsAlwaysMarkedDemo() async throws {
        for scenario in ScriptedScenario.allCases {
            let batch = try await detections(scenario: scenario)
            #expect(batch.isDemo, "场景 \(scenario.rawValue) 的 isDemo 必须为 true")
            #expect(batch.modelVersion.hasPrefix("demo-"), "场景 \(scenario.rawValue) 的版本号必须带 demo- 前缀")
        }
    }

    @Test func detectionsCarryDemoModelVersion() async throws {
        let batch = try await detections(scenario: .normal)
        #expect(batch.detections.allSatisfy { $0.modelVersion == ScriptedDemoDetectionService.demoModelVersion })
    }

    // MARK: - 场景行为

    @Test func normalContainsAllExpectedParts() async throws {
        let batch = try await detections(scenario: .normal)
        for expectation in ruleSet.expectations {
            let found = batch.detections.filter { $0.partID == expectation.partID && $0.occlusion != .occluded }
            #expect(found.count == expectation.requiredCount, "\(expectation.partID) 应检出 \(expectation.requiredCount) 个")
            #expect(found.allSatisfy { $0.confidence >= 0.85 })
        }
    }

    @Test func missingPartDropsAffectedPart() async throws {
        let batch = try await detections(scenario: .missingPart)
        let affected = ruleSet.expectations[0].partID
        #expect(!batch.detections.contains { $0.partID == affected })
        // 其余零件不受影响
        let others = ruleSet.expectations.dropFirst()
        for expectation in others {
            #expect(batch.detections.filter { $0.partID == expectation.partID }.count == expectation.requiredCount)
        }
    }

    @Test func wrongPartIntroducesForeignPart() async throws {
        let batch = try await detections(scenario: .wrongPart)
        #expect(batch.detections.contains { $0.partID == PartID("DEMO-FOREIGN") })
    }

    @Test func similarPartReplacesWithSimilar() async throws {
        let batch = try await detections(scenario: .similarPart)
        let affected = ruleSet.expectations[0]
        #expect(!batch.detections.contains { $0.partID == affected.partID })
        #expect(batch.detections.contains { $0.partID == affected.similarPartIDs.first })
    }

    @Test func occludedMarksAffectedAsOccluded() async throws {
        let batch = try await detections(scenario: .occluded)
        let affected = ruleSet.expectations[0]
        let hits = batch.detections.filter { $0.partID == affected.partID }
        #expect(!hits.isEmpty)
        #expect(hits.allSatisfy { $0.occlusion == .occluded })
    }

    @Test func extraPartAddsForeignPartInCorner() async throws {
        let batch = try await detections(scenario: .extraPart)
        #expect(batch.detections.contains { $0.partID == PartID("DEMO-FOREIGN") })
    }

    @Test func positionOffsetMovesAffectedOutOfZone() async throws {
        let batch = try await detections(scenario: .positionOffset)
        let affected = ruleSet.expectations[0]
        guard let zone = affected.zone else {
            Issue.record("期望件应定义 zone")
            return
        }
        let hits = batch.detections.filter { $0.partID == affected.partID }
        #expect(!hits.isEmpty)
        #expect(hits.allSatisfy { !$0.box.centerIsInside(zone) })
    }

    @Test func orientationFlippedFlipsOrientationCheckedPart() async throws {
        let batch = try await detections(scenario: .orientationFlipped)
        let oriented = ruleSet.expectations.first { $0.requiresOrientationCheck }
        #expect(oriented != nil)
        let hits = batch.detections.filter { $0.partID == oriented!.partID }
        #expect(hits.allSatisfy { $0.orientation?.isFlipped == true })
    }

    // MARK: - 与规则引擎的端到端集成

    @Test func normalScenarioPassesRuleEngine() async throws {
        let batch = try await detections(scenario: .normal)
        let result = DefaultRuleEngine().evaluate(batch: batch, ruleSet: ruleSet, config: .standard)
        #expect(result.verdict == InspectionVerdict.ok)
        #expect(result.isDemo)
    }

    @Test func missingPartScenarioYieldsNG() async throws {
        let batch = try await detections(scenario: .missingPart)
        let result = DefaultRuleEngine().evaluate(batch: batch, ruleSet: ruleSet, config: .standard)
        #expect(result.verdict == InspectionVerdict.ng)
        let affected = ruleSet.expectations[0].partID
        #expect(result.issues.contains { $0.kind == .missing && $0.partID == affected })
    }

    @Test func similarScenarioIsReviewWithSingleExpectationRuleSet() async throws {
        // 单期望规则集：相似件只产生 similarPart 复核，不与"错位铰链"的 NG 混淆
        let single = TestFixtures.hingeLOnlyRuleSet()
        let service = ScriptedDemoDetectionService(ruleSet: single, scenario: .similarPart, seed: 7)
        let batch = try await service.detect(image: image)
        let result = DefaultRuleEngine().evaluate(batch: batch, ruleSet: single, config: .standard)
        #expect(result.verdict == InspectionVerdict.review)
        #expect(result.issues.contains { $0.kind == .similarPart })
    }

    @Test func emptyRuleSetThrows() async {
        let empty = AssemblyRuleSet(version: "1.0.0", vehicleModelCode: "NONE", expectations: [])
        let service = ScriptedDemoDetectionService(ruleSet: empty)
        await #expect(throws: DetectionServiceError.self) {
            _ = try await service.detect(image: image)
        }
    }
}
