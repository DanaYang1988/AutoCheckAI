import Foundation

/// 演示场景：演示检测器按脚本修改期望清单的生成结果，验证规则引擎与 UI 全链路。
/// 8 个场景覆盖判定矩阵的主要分支。
public enum ScriptedScenario: String, Codable, CaseIterable, Sendable {
    /// 全部零件就位（期望通过 OK）
    case normal
    /// 受影响零件缺失（漏装）
    case missingPart
    /// 受影响位置装了未知零件（错装）
    case wrongPart
    /// 受影响位置装了相似件（疑似相似件，需复核）
    case similarPart
    /// 受影响零件被遮挡
    case occluded
    /// 画面中出现多余外来件（多装异物）
    case extraPart
    /// 受影响零件装偏（位置偏差）
    case positionOffset
    /// 受影响零件方向装反
    case orientationFlipped
}

/// 确定性随机数生成器（SplitMix64）：固定种子 → 固定输出序列。
/// 演示检测器依赖它保证每次运行结果完全可重现。
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// 演示检测器：按场景脚本**确定性**地生成检测输入。
///
/// 诚实性设计（硬性要求）：
/// - 模型版本号固定 "demo-scripted-1.0.0"（demo- 前缀）
/// - DetectionBatch.isDemo 恒为 true，贯穿结果页横幅与历史记录"演示"章
/// - 输出与图像内容无关、由场景脚本驱动——演示的是规则引擎与 UI 链路，
///   绝不冒充真实 AI 检测结果
///
/// 场景默认作用于第一个期望件；orientationFlipped 默认作用于第一个
/// 要求方向检查的期望件。
public struct ScriptedDemoDetectionService: DetectionService {
    /// 演示模型版本号（demo- 前缀标识）
    public static let demoModelVersion = "demo-scripted-1.0.0"

    public let ruleSet: AssemblyRuleSet
    public let scenario: ScriptedScenario
    private let seed: UInt64

    public init(ruleSet: AssemblyRuleSet, scenario: ScriptedScenario = .normal, seed: UInt64 = 0xACED) {
        self.ruleSet = ruleSet
        self.scenario = scenario
        self.seed = seed
    }

    public func detect(image: ImageInput) async throws -> DetectionBatch {
        guard !ruleSet.expectations.isEmpty else {
            throw DetectionServiceError.ruleSetMissing(vehicleModelCode: ruleSet.vehicleModelCode)
        }

        let affected = affectedPartID()
        var rng = SplitMix64(seed: seed)
        var detections: [PartDetection] = []

        for (index, expectation) in ruleSet.expectations.enumerated() {
            let isAffected = expectation.partID == affected
            if scenario == .missingPart && isAffected {
                continue // 漏装：不生成该件的任何检测
            }

            for slot in 0..<expectation.requiredCount {
                var box = placementBox(for: expectation, slot: slot)
                // 确定性微扰，使多个框不重叠且同框有轻微差异
                box = jittered(box, amount: 0.02, rng: &rng)

                let partID = scenarioPartID(for: expectation, isAffected: isAffected)
                let confidence = 0.94 + 0.01 * Double(index % 4) // 0.94...0.97 确定性可信
                let occlusion: OcclusionState = (scenario == .occluded && isAffected) ? .occluded : .visible
                var orientation: Orientation?
                if expectation.requiresOrientationCheck {
                    if scenario == .orientationFlipped && isAffected {
                        orientation = Orientation(rollDegrees: 0, isFlipped: true)
                    } else {
                        orientation = Orientation(rollDegrees: 0)
                    }
                }

                if scenario == .positionOffset && isAffected {
                    box = offsetOutOfZone(box, expectation: expectation)
                }

                detections.append(PartDetection(
                    detectionID: deterministicUUID(rng: &rng),
                    partID: partID,
                    confidence: confidence,
                    box: box,
                    candidates: [DetectionCandidate(partID: partID, confidence: confidence)],
                    occlusion: occlusion,
                    orientation: orientation,
                    modelVersion: Self.demoModelVersion
                ))
            }
        }

        // 多装异物：在角落添加一个外来件
        if scenario == .extraPart {
            detections.append(PartDetection(
                detectionID: deterministicUUID(rng: &rng),
                partID: PartID("DEMO-FOREIGN"),
                confidence: 0.95,
                box: BoundingBox(x: 0.85, y: 0.85, width: 0.08, height: 0.08),
                candidates: [DetectionCandidate(partID: PartID("DEMO-FOREIGN"), confidence: 0.95)],
                occlusion: .visible,
                orientation: nil,
                modelVersion: Self.demoModelVersion
            ))
        }

        return DetectionBatch(
            detections: detections,
            modelVersion: Self.demoModelVersion,
            isDemo: true,
            producedAt: Date()
        )
    }

    // MARK: - 场景目标

    /// 场景作用的期望件。orientationFlipped 优先选择要求方向检查的期望件。
    private func affectedPartID() -> PartID {
        if scenario == .orientationFlipped {
            if let oriented = ruleSet.expectations.first(where: { $0.requiresOrientationCheck }) {
                return oriented.partID
            }
        }
        return ruleSet.expectations[0].partID
    }

    private func scenarioPartID(for expectation: PartExpectation, isAffected: Bool) -> PartID {
        guard isAffected else { return expectation.partID }
        switch scenario {
        case .wrongPart:
            return PartID("DEMO-FOREIGN")
        case .similarPart:
            // 取相似清单首项；无相似清单时回退到另一期望件的 ID，保证场景仍可演示
            if let similar = expectation.similarPartIDs.first {
                return similar
            }
            let others = ruleSet.expectations.filter { $0.partID != expectation.partID }
            return others.first?.partID ?? PartID("DEMO-SIMILAR")
        default:
            return expectation.partID
        }
    }

    // MARK: - 摆放

    /// 期望件的检测框位置：zone 内横向排布；无 zone 时按网格排布。
    private func placementBox(for expectation: PartExpectation, slot: Int) -> BoundingBox {
        if let zone = expectation.zone {
            let size = min(zone.width, zone.height) * 0.3
            let step = expectation.requiredCount > 1
                ? zone.width * 0.4 / Double(expectation.requiredCount - 1)
                : 0
            let centerX = zone.x + zone.width * 0.3 + step * Double(slot)
            let centerY = zone.y + zone.height * 0.5
            return BoundingBox(x: centerX - size / 2, y: centerY - size / 2, width: size, height: size)
        } else {
            let size = 0.12
            let x = 0.15 + 0.2 * Double(slot)
            let y = 0.4 + 0.15 * Double(slot % 3)
            return BoundingBox(x: x, y: y, width: size, height: size)
        }
    }

    /// 位置偏移场景：把框推向远离图像中心的一侧（保持确定性），确保中心出 zone。
    private func offsetOutOfZone(_ box: BoundingBox, expectation: PartExpectation) -> BoundingBox {
        guard let zone = expectation.zone else {
            return BoundingBox(x: min(box.x + 0.4, 0.8), y: box.y, width: box.width, height: box.height)
        }
        let direction: Double = zone.centerX < 0.5 ? 1 : -1
        var shifted = BoundingBox(
            x: box.x + direction * 0.4,
            y: box.y,
            width: box.width,
            height: box.height
        )
        // 极端窄 zone 兜底：直接放到 zone 外侧（构造钳制可能改变结果，再校验一次）
        if shifted.centerIsInside(zone) {
            let x = direction > 0 ? zone.x + zone.width + 0.05 : zone.x - box.width - 0.05
            shifted = BoundingBox(x: x, y: box.y, width: box.width, height: box.height)
        }
        return shifted
    }

    private func jittered(_ box: BoundingBox, amount: Double, rng: inout SplitMix64) -> BoundingBox {
        let dx = Double.random(in: -amount...amount, using: &rng)
        let dy = Double.random(in: -amount...amount, using: &rng)
        return BoundingBox(x: box.x + dx, y: box.y + dy, width: box.width, height: box.height)
    }

    /// 从随机源生成确定性 UUID，保证演示检测批可逐字段比较。
    private func deterministicUUID(rng: inout SplitMix64) -> UUID {
        let a = rng.next()
        let b = rng.next()
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 {
            let shift = UInt64(8 * i)
            bytes[i] = UInt8(truncatingIfNeeded: a >> shift)
            bytes[i + 8] = UInt8(truncatingIfNeeded: b >> shift)
        }
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}
