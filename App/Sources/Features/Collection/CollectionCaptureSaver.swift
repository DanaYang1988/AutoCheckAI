import Foundation
import SwiftData

/// 采集保存管线：字段校验 → 原图落盘（UUID 名不覆盖）→ SHA-256 → 重复检测 → 入库。
/// 独立于 UI（@MainActor 同步执行），测试可用任意 Data 驱动。
enum CollectionCaptureSaver {
    struct Input {
        var imageData: Data
        var partIDRaw: String
        var physicalSampleID: String
        var vehicleModelCode: String
        var batchID: String
        var viewAngle: CaptureViewAngle
        var lighting: CaptureLightingCondition
        var capturedAt: Date
        var qualityRaw: String
        var sharpnessScore: Double
        var sourceRaw: String
        var sourceConfirmed: Bool
    }

    @MainActor
    static func save(_ input: Input, context: ModelContext) throws -> CaptureImageEntity {
        // 1) 字段校验（不放宽任何校验）
        try CollectionValidator.validateCaptureFields(
            partID: input.partIDRaw,
            physicalSampleID: input.physicalSampleID,
            vehicleModelCode: input.vehicleModelCode,
            viewAngle: input.viewAngle,
            lighting: input.lighting
        )

        // 2) 原图落盘：UUID 文件名，同名存在即抛错（不覆盖保护在存储层）
        let (relativePath, sha256Hex) = try CollectionImageStore.shared.saveImage(input.imageData)

        // 3) 重复检测（同批次内相同 SHA-256）：标记 duplicate，首张为基准。
        // #Predicate 不支持对捕获结构体的成员访问，先提升为局部常量
        let hashForDuplicateCheck = sha256Hex
        let batchForDuplicateCheck = input.batchID
        let duplicateDescriptor = FetchDescriptor<CaptureImageEntity>(
            predicate: #Predicate {
                $0.sha256Hex == hashForDuplicateCheck && $0.batchID == batchForDuplicateCheck
            }
        )
        let existingDuplicates = (try? context.fetch(duplicateDescriptor)) ?? []
        let isDuplicate = !existingDuplicates.isEmpty
        let duplicateOfImageID = existingDuplicates.first?.imageID

        // 4) 来源解析：未知来源安全降级为 imported（绝不冒充设备直采）
        let source = CaptureSource(rawValue: input.sourceRaw) ?? .imported

        // 5) 唯一性守卫 + 入库
        let imageID = UUID().uuidString
        try CollectionUniqueGuard.ensureImageIDAvailable(imageID, context: context)

        let entity = CaptureImageEntity(
            imageID: imageID,
            partIDRaw: input.partIDRaw,
            physicalSampleID: input.physicalSampleID,
            vehicleModelCode: input.vehicleModelCode,
            viewAngleRaw: input.viewAngle.rawValue,
            lightingConditionRaw: input.lighting.rawValue,
            batchID: input.batchID,
            capturedAt: input.capturedAt,
            imageRelativePath: relativePath,
            qualityRaw: input.qualityRaw,
            sharpnessScore: input.sharpnessScore,
            sha256Hex: sha256Hex,
            sourceRaw: source.rawValue,
            sourceConfirmed: input.sourceConfirmed,
            isDuplicate: isDuplicate,
            duplicateOfImageID: duplicateOfImageID,
            isExportable: CollectionQualityMapper.isExportable(
                qualityRaw: input.qualityRaw,
                source: source,
                isDuplicate: isDuplicate,
                sourceConfirmed: input.sourceConfirmed
            )
        )
        context.insert(entity)
        try context.save()
        return entity
    }
}
