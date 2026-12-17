import Foundation

/// 默认规则引擎：全项目装配判定的唯一真实实现（纯函数，无状态）。
///
/// 判定矩阵详见 Docs/rule-engine.md。执行顺序固定：
/// 逐期望件评估（数量/位置/方向/相似件）→ 全局外来件 → 聚合裁决。
///
/// 硬保证：任何 lowConfidence 问题存在时，最终裁决封顶为 review——
/// "低置信度绝不自动 OK" 由聚合函数统一实现，不依赖各分支自觉。
public struct DefaultRuleEngine: RuleEngine, Sendable {
    public init() {}

    public func evaluate(
        batch: DetectionBatch,
        ruleSet: AssemblyRuleSet,
        config: RuleEngineConfig,
        inspectedAt: Date = Date()
    ) -> InspectionResult {
        var issues: [InspectionIssue] = []
        var counts: [String: Int] = [:]

        // 全部期望件 + 全部相似件 = "规则集认识的零件"
        let knownPartIDs = Set(ruleSet.expectations.map(\.partID))
            .union(Set(ruleSet.expectations.flatMap(\.similarPartIDs)))

        for expectation in ruleSet.expectations {
            evaluateExpectation(
                expectation,
                batch: batch,
                ruleSet: ruleSet,
                config: config,
                knownPartIDs: knownPartIDs,
                issues: &issues,
                counts: &counts
            )
        }

        evaluateForeignDetections(
            batch: batch,
            ruleSet: ruleSet,
            config: config,
            knownPartIDs: knownPartIDs,
            issues: &issues
        )

        return InspectionResult(
            inspectionID: UUID(),
            verdict: aggregate(issues),
            issues: issues,
            counts: counts,
            detections: batch.detections,
            vehicleModelCode: ruleSet.vehicleModelCode,
            ruleSetVersion: ruleSet.version,
            modelVersion: batch.modelVersion,
            isDemo: batch.isDemo,
            inspectedAt: inspectedAt
        )
    }

    // MARK: - 单期望件评估

    private func evaluateExpectation(
        _ expectation: PartExpectation,
        batch: DetectionBatch,
        ruleSet: AssemblyRuleSet,
        config: RuleEngineConfig,
        knownPartIDs: Set<PartID>,
        issues: inout [InspectionIssue],
        counts: inout [String: Int]
    ) {
        let partID = expectation.partID
        let partDetections = batch.detections.filter { $0.partID == partID }
        let buckets = QuantityCounter.counts(for: partID, in: partDetections, config: config)

        let trusted = partDetections.filter {
            $0.confidence >= config.okConfidenceThreshold && $0.occlusion != .occluded
        }

        // 位置分桶：仅对可信检测判断 zone 内/外
        var inZoneTrusted = trusted
        var outOfZoneTrusted: [PartDetection] = []
        if let zone = expectation.zone {
            inZoneTrusted = trusted.filter { zoneMatches($0, zone: zone, config: config) }
            outOfZoneTrusted = trusted.filter { !zoneMatches($0, zone: zone, config: config) }
        }
        let installedCount = inZoneTrusted.count
        counts[partID.rawValue] = installedCount

        // 1) 低置信（可疑 + 不可信）：保守原则，一律复核
        if buckets.suspicious > 0 || buckets.unreliable > 0 {
            issues.append(InspectionIssue(kind: .lowConfidence, partID: partID, severity: .warning))
        }

        // 2) 遮挡：不参与缺失判定（既不算有也不算没有）
        if buckets.occluded > 0 {
            issues.append(InspectionIssue(kind: .occluded, partID: partID, severity: .warning))
        }

        // 3) 位置偏差（仅可信检测）：中心出 zone 为偏移；
        //    与 zone 完全无交集为严重偏移（error），有交集为轻微偏移（warning）
        if let zone = expectation.zone {
            for detection in outOfZoneTrusted {
                let severe = detection.box.iou(with: zone) == 0
                issues.append(InspectionIssue(
                    kind: .positionDeviation,
                    partID: partID,
                    severity: severe ? .error : .warning
                ))
            }
        }

        // 4) 数量判定
        let similarHits = similarDetections(for: expectation, in: batch, config: config)
        if installedCount == expectation.requiredCount {
            // 数量正确（低置信/遮挡/位置问题已在上方单独产生）
        } else if installedCount == 0 {
            // 只有"什么都没有"（无可信、无疑似、无遮挡）才进入缺失判断：
            // - 有低置信检测 → 只报 lowConfidence 复核，绝不误判漏装 NG
            // - 有相似件命中 → 是"疑似装错"而非"缺失"，交给相似件分支
            if buckets.suspicious == 0 && buckets.unreliable == 0
                && buckets.occluded == 0 && similarHits.isEmpty {
                if anchorEvidenceExists(for: expectation, in: batch, ruleSet: ruleSet, config: config) {
                    issues.append(InspectionIssue(kind: .missing, partID: partID, severity: .error))
                } else {
                    issues.append(InspectionIssue(kind: .notDetected, partID: partID, severity: .warning))
                }
            }
        } else if installedCount < expectation.requiredCount {
            issues.append(InspectionIssue(kind: .insufficientCount, partID: partID, severity: .error))
        } else {
            issues.append(InspectionIssue(kind: .excessCount, partID: partID, severity: .error))
        }

        // 5) 相似件：无可信 primary 且 zone 内命中相似清单 → 疑似相似件。
        //    语义是"疑似错装"，需要人眼确认，所以只给 warning（永不自动 NG）。
        //    若 primary 存在，相似命中由该相似件自身的期望条目处理，避免重复报告。
        if installedCount == 0, !expectation.similarPartIDs.isEmpty, !similarHits.isEmpty {
            issues.append(InspectionIssue(kind: .similarPart, partID: partID, severity: .warning))
        }

        // 6) 方向检查：仅对 zone 内可信检测
        if expectation.requiresOrientationCheck {
            for detection in inZoneTrusted {
                guard let orientation = detection.orientation else {
                    // 要求查方向但模型未输出：视为方向信息缺失，必须复核
                    issues.append(InspectionIssue(kind: .lowConfidence, partID: partID, severity: .warning))
                    continue
                }
                if orientation.isFlipped == true {
                    issues.append(InspectionIssue(kind: .orientationError, partID: partID, severity: .error))
                    continue
                }
                if let roll = orientation.rollDegrees,
                   normalizedAngleDeviation(roll) > expectation.orientationToleranceDegrees {
                    issues.append(InspectionIssue(kind: .orientationError, partID: partID, severity: .error))
                }
            }
        }
    }

    // MARK: - 全局外来件

    /// 规则集不认识的零件（不属于任何期望件、也不在任何相似清单）：
    /// 落在某个 zone 内 → wrongPart 错装；不在任何 zone → extraPart 多装异物。
    private func evaluateForeignDetections(
        batch: DetectionBatch,
        ruleSet: AssemblyRuleSet,
        config: RuleEngineConfig,
        knownPartIDs: Set<PartID>,
        issues: inout [InspectionIssue]
    ) {
        let zonedExpectations = ruleSet.expectations.filter { $0.zone != nil }
        for detection in batch.detections {
            guard !knownPartIDs.contains(detection.partID) else { continue }
            // 低于复核阈值的检测未形成有效检测，不参与判定
            guard detection.confidence >= config.reviewConfidenceThreshold else { continue }
            guard detection.occlusion != .occluded else { continue }

            let severity: Severity = detection.confidence >= config.okConfidenceThreshold ? .error : .warning
            let matchedZone = zonedExpectations.first { expectation in
                guard let zone = expectation.zone else { return false }
                return zoneMatches(detection, zone: zone, config: config)
            }
            let kind: ViolationKind = matchedZone != nil ? .wrongPart : .extraPart
            issues.append(InspectionIssue(kind: kind, partID: detection.partID, severity: severity))
        }
    }

    // MARK: - 辅助

    /// 相似件命中：top-1 在期望件的相似清单内、置信度达到复核线、未被遮挡、
    /// 且（当期望件有 zone 时）落在该 zone 内。
    private func similarDetections(
        for expectation: PartExpectation,
        in batch: DetectionBatch,
        config: RuleEngineConfig
    ) -> [PartDetection] {
        batch.detections.filter { detection in
            guard expectation.similarPartIDs.contains(detection.partID) else { return false }
            guard detection.confidence >= config.reviewConfidenceThreshold else { return false }
            guard detection.occlusion != .occluded else { return false }
            if let zone = expectation.zone {
                return zoneMatches(detection, zone: zone, config: config)
            }
            return true
        }
    }

    /// 锚点证据：期望件所在区域内有"其他期望件"的可信检测，证明画面拍到且能看清。
    /// 只有锚点成立，"看不见"才能升级为"真漏装"；否则诚实输出"未检测到"。
    private func anchorEvidenceExists(
        for expectation: PartExpectation,
        in batch: DetectionBatch,
        ruleSet: AssemblyRuleSet,
        config: RuleEngineConfig
    ) -> Bool {
        let otherExpectedPartIDs = Set(ruleSet.expectations.map(\.partID)).subtracting([expectation.partID])
        return batch.detections.contains { detection in
            guard otherExpectedPartIDs.contains(detection.partID) else { return false }
            guard detection.confidence >= config.anchorConfidenceForAbsence else { return false }
            guard detection.occlusion != .occluded else { return false }
            if let zone = expectation.zone {
                return zoneMatches(detection, zone: zone, config: config)
            }
            return true
        }
    }

    /// zone 匹配（模式见 RuleEngineConfig.ZoneMatchMode 注释）
    private func zoneMatches(_ detection: PartDetection, zone: BoundingBox, config: RuleEngineConfig) -> Bool {
        switch config.zoneMatchMode {
        case .containment:
            return detection.box.centerIsInside(zone)
        case .centerDistance:
            return detection.box.centerDistance(to: zone) <= config.zoneCenterTolerance
        case .iou:
            return detection.box.iou(with: zone) >= config.zoneIoUMinimum
        }
    }

    /// 角度偏差折算到 [0,180]：180° 与 -180° 视为同等的"装反"。
    private func normalizedAngleDeviation(_ degrees: Double) -> Double {
        let remainder = degrees.truncatingRemainder(dividingBy: 360)
        let magnitude = abs(remainder)
        return min(magnitude, 360 - magnitude)
    }

    /// 聚合裁决：
    /// 任一 error → ng；否则任一 warning → review；否则 ok。
    /// 硬封顶：存在 lowConfidence 问题 → 至少 review（低置信度绝不自动 OK）。
    private func aggregate(_ issues: [InspectionIssue]) -> InspectionVerdict {
        if issues.contains(where: { $0.severity == .error }) {
            return .ng
        }
        if issues.contains(where: { $0.kind == .lowConfidence }) {
            return .review
        }
        if !issues.isEmpty {
            return .review
        }
        return .ok
    }
}
