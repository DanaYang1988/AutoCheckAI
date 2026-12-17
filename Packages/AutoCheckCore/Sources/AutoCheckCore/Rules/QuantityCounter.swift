import Foundation

/// 数量统计：按置信度分带统计某零件的检测数（可信/可疑/不可信/被遮挡）。
/// 独立纯函数，规则引擎与测试共用同一实现。
public enum QuantityCounter {
    public struct Counts: Equatable, Sendable {
        /// c ≥ okConfidenceThreshold，可参与数量判定
        public var trusted: Int = 0
        /// reviewThreshold ≤ c < okThreshold，数量存疑
        public var suspicious: Int = 0
        /// c < reviewThreshold，未形成有效检测
        public var unreliable: Int = 0
        /// 被遮挡：不参与缺失判定（既不算有也不算没有）
        public var occluded: Int = 0
    }

    /// 统计指定零件的检测分带。
    public static func counts(
        for partID: PartID,
        in detections: [PartDetection],
        config: RuleEngineConfig
    ) -> Counts {
        var result = Counts()
        for detection in detections where detection.partID == partID {
            if detection.occlusion == .occluded {
                result.occluded += 1
            } else if detection.confidence >= config.okConfidenceThreshold {
                result.trusted += 1
            } else if detection.confidence >= config.reviewConfidenceThreshold {
                result.suspicious += 1
            } else {
                result.unreliable += 1
            }
        }
        return result
    }
}
