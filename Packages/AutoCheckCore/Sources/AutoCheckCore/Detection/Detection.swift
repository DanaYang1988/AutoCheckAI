import Foundation

/// 置信度钳制到 [0,1]。
@inline(__always)
func clampedConfidence(_ value: Double) -> Double {
    min(max(value, 0), 1)
}

/// top-K 候选项：某零件类别的单条候选。
public struct DetectionCandidate: Codable, Hashable, Sendable {
    public var partID: PartID
    public var confidence: Double

    public init(partID: PartID, confidence: Double) {
        self.partID = partID
        self.confidence = clampedConfidence(confidence)
    }
}

/// 安装方向估计（识别层输出；nil 表示模型不输出该项信息）。
public struct Orientation: Codable, Hashable, Sendable {
    /// 相对正立的旋转角（度）。0=正立，90/180/270 常见档位。
    public var rollDegrees: Double?
    /// 是否镜像翻转。
    public var isFlipped: Bool?

    public init(rollDegrees: Double? = nil, isFlipped: Bool? = nil) {
        self.rollDegrees = rollDegrees
        self.isFlipped = isFlipped
    }
}

/// 单条零件检测：识别层的原始输出，不含任何装配判断。
public struct PartDetection: Codable, Hashable, Sendable {
    public var detectionID: UUID
    /// top-1 类别
    public var partID: PartID
    /// top-1 置信度 [0,1]
    public var confidence: Double
    public var box: BoundingBox
    /// top-K 候选（含 top-1），相似件判定依据
    public var candidates: [DetectionCandidate]
    public var occlusion: OcclusionState
    public var orientation: Orientation?
    /// 产生该检测的模型版本（演示器固定 "demo-scripted-1.0.0"）
    public var modelVersion: String

    public init(
        detectionID: UUID = UUID(),
        partID: PartID,
        confidence: Double,
        box: BoundingBox,
        candidates: [DetectionCandidate] = [],
        occlusion: OcclusionState = .visible,
        orientation: Orientation? = nil,
        modelVersion: String
    ) {
        self.detectionID = detectionID
        self.partID = partID
        self.confidence = clampedConfidence(confidence)
        self.box = box
        self.candidates = candidates
        self.occlusion = occlusion
        self.orientation = orientation
        self.modelVersion = modelVersion
    }
}

/// 一次推理的检测批次。isDemo 是硬性诚实标记，贯穿结果页与持久化记录。
public struct DetectionBatch: Codable, Sendable {
    public var detections: [PartDetection]
    public var modelVersion: String
    public var isDemo: Bool
    public var producedAt: Date

    public init(
        detections: [PartDetection],
        modelVersion: String,
        isDemo: Bool,
        producedAt: Date = Date()
    ) {
        self.detections = detections
        self.modelVersion = modelVersion
        self.isDemo = isDemo
        self.producedAt = producedAt
    }
}

/// 识别层错误。
public enum DetectionServiceError: Error, Equatable, Sendable {
    /// 模型未配置/未安装（第二阶段真实模型接入后的主要错误路径）
    case modelUnavailable(modelName: String)
    /// 图像被服务拒绝（尺寸/格式不满足要求）
    case imageRejected(reason: String)
    /// 演示器缺少绑定规则集
    case ruleSetMissing(vehicleModelCode: String)
}
