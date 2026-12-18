import Foundation
import SwiftData

// 采集数据实体（阶段三 A）。
// 与检测记录（InspectionRecordEntity）完全独立，互不混淆；
// 无任何演示模式字段——真实采集数据与 Demo 体系在类型层面隔离。

/// 实物样本：一个物理零件实体（同一 PartID 可有多个样本，编号唯一）。
@Model
final class PhysicalSampleEntity {
    @Attribute(.unique) var sampleID: String
    var partIDRaw: String
    var vehicleModelCode: String
    var note: String
    var createdAt: Date

    init(sampleID: String, partIDRaw: String, vehicleModelCode: String, note: String = "", createdAt: Date = Date()) {
        self.sampleID = sampleID
        self.partIDRaw = partIDRaw
        self.vehicleModelCode = vehicleModelCode
        self.note = note
        self.createdAt = createdAt
    }
}

/// 拍摄批次：一次现场采集会话。
@Model
final class CaptureBatchEntity {
    @Attribute(.unique) var batchID: String
    var name: String
    var vehicleModelCode: String
    var note: String
    var createdAt: Date
    @Relationship(deleteRule: .cascade, inverse: \CaptureImageEntity.batch)
    var images: [CaptureImageEntity] = []

    init(batchID: String, name: String, vehicleModelCode: String, note: String = "", createdAt: Date = Date()) {
        self.batchID = batchID
        self.name = name
        self.vehicleModelCode = vehicleModelCode
        self.note = note
        self.createdAt = createdAt
    }
}

/// 采集图片：一张原始照片的完整元数据（导出 CSV 的 10 个必需字段 + 扩展字段）。
@Model
final class CaptureImageEntity {
    // ── 必需 10 字段 ──
    /// image_id
    @Attribute(.unique) var imageID: String
    /// part_id
    var partIDRaw: String
    /// physical_sample_id
    var physicalSampleID: String
    /// vehicle_model
    var vehicleModelCode: String
    /// view_angle（CaptureViewAngle.rawValue）
    var viewAngleRaw: String
    /// lighting_condition（CaptureLightingCondition.rawValue）
    var lightingConditionRaw: String
    /// capture_batch
    var batchID: String
    /// captured_at
    var capturedAt: Date
    /// image_path（相对路径，如 "CaptureImages/<uuid>.jpg"）
    var imageRelativePath: String
    /// image_quality_status："pass" 或 "fail:blur,tooDark,resolution"
    var qualityRaw: String

    // ── 扩展字段 ──
    /// 清晰度分数（Laplacian 方差，质量分析留痕）
    var sharpnessScore: Double
    /// SHA-256（原图字节哈希，导出完整性校验与重复检测）
    var sha256Hex: String
    /// 数据来源标识（Demo 隔离：正式数据集只接受 device）
    var sourceRaw: String
    /// 相册导入来源的用户确认真实性标志（来源记录保留 imported，确认位单独留痕）
    var sourceConfirmed: Bool
    /// 是否重复图片（同批次内相同哈希的首张为 false）
    var isDuplicate: Bool
    /// 重复于哪张图片（imageID）
    var duplicateOfImageID: String?
    /// 是否可进入正式训练数据集（质量达标 + device 来源 + 非重复）
    var isExportable: Bool
    var note: String

    var batch: CaptureBatchEntity?

    init(
        imageID: String,
        partIDRaw: String,
        physicalSampleID: String,
        vehicleModelCode: String,
        viewAngleRaw: String,
        lightingConditionRaw: String,
        batchID: String,
        capturedAt: Date,
        imageRelativePath: String,
        qualityRaw: String,
        sharpnessScore: Double,
        sha256Hex: String,
        sourceRaw: String,
        sourceConfirmed: Bool = false,
        isDuplicate: Bool = false,
        duplicateOfImageID: String? = nil,
        isExportable: Bool,
        note: String = ""
    ) {
        self.imageID = imageID
        self.partIDRaw = partIDRaw
        self.physicalSampleID = physicalSampleID
        self.vehicleModelCode = vehicleModelCode
        self.viewAngleRaw = viewAngleRaw
        self.lightingConditionRaw = lightingConditionRaw
        self.batchID = batchID
        self.capturedAt = capturedAt
        self.imageRelativePath = imageRelativePath
        self.qualityRaw = qualityRaw
        self.sharpnessScore = sharpnessScore
        self.sha256Hex = sha256Hex
        self.sourceRaw = sourceRaw
        self.sourceConfirmed = sourceConfirmed
        self.isDuplicate = isDuplicate
        self.duplicateOfImageID = duplicateOfImageID
        self.isExportable = isExportable
        self.note = note
    }
}
