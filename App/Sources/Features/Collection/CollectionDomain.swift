import Foundation
import SwiftData
import AutoCheckCore

// 数据采集领域类型（阶段三 A）。Core 规则引擎冻结——本模块全部为 App 层类型，
// 与检测/演示体系在类型层面完全隔离（无 isDemo、无 DetectionService 引用）。

/// 拍摄视角。
enum CaptureViewAngle: String, CaseIterable, Codable, Sendable {
    case front   // 正面
    case back    // 背面
    case left    // 左侧
    case right   // 右侧
    case oblique // 斜面
}

/// 光照条件。
enum CaptureLightingCondition: String, CaseIterable, Codable, Sendable {
    case indoorLED        // 室内 LED
    case indoorFluorescent // 室内荧光灯
    case outdoorSun       // 室外日光
    case outdoorCloud     // 室外阴天
}

/// 数据来源标识（Demo 隔离硬要求：正式训练数据集只接受 device 来源）。
enum CaptureSource: String, Codable, Sendable {
    case device // 相机真实采集
    case imported // 相册导入（模拟器兜底/临时导入，默认不进正式数据集）
}

/// 采集数据校验错误。
enum CollectionValidationError: Error, Equatable, Sendable {
    case emptyField(String)
    case invalidFormat(String, value: String)
    /// 唯一性冲突（SwiftData @Attribute(.unique) 本地保存不强制，应用层显式守卫）
    case duplicateID(String, value: String)
}

/// 采集领域校验（纯函数，CI 可测）。
enum CollectionValidator {
    /// 编号格式：字母数字 + 连字符 + 下划线，非空。
    static func validateIdentifier(_ value: String, fieldName: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            throw CollectionValidationError.emptyField(fieldName)
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw CollectionValidationError.invalidFormat(fieldName, value: trimmed)
        }
    }

    /// 采集图片必填字段整体校验（保存入库前调用；不放宽任何校验）。
    static func validateCaptureFields(
        partID: String,
        physicalSampleID: String,
        vehicleModelCode: String,
        viewAngle: CaptureViewAngle,
        lighting: CaptureLightingCondition
    ) throws {
        try validateIdentifier(partID, fieldName: "part_id")
        try validateIdentifier(physicalSampleID, fieldName: "physical_sample_id")
        try validateIdentifier(vehicleModelCode, fieldName: "vehicle_model")
        // 枚举本身就是类型安全的（不存在的角度/光照无法构造）
    }
}

/// 唯一性守卫（App 层强制）：@Attribute(.unique) 只对 CloudKit 去重生效，
/// 本地存储不抛错——插入前必须显式检查，重复即拒绝。
enum CollectionUniqueGuard {
    static func ensureImageIDAvailable(_ imageID: String, context: ModelContext) throws {
        let descriptor = FetchDescriptor<CaptureImageEntity>(
            predicate: #Predicate { $0.imageID == imageID }
        )
        guard (try? context.fetchCount(descriptor)) == 0 else {
            throw CollectionValidationError.duplicateID("image_id", value: imageID)
        }
    }

    static func ensureSampleIDAvailable(_ sampleID: String, context: ModelContext) throws {
        let descriptor = FetchDescriptor<PhysicalSampleEntity>(
            predicate: #Predicate { $0.sampleID == sampleID }
        )
        guard (try? context.fetchCount(descriptor)) == 0 else {
            throw CollectionValidationError.duplicateID("physical_sample_id", value: sampleID)
        }
    }

    static func ensureBatchIDAvailable(_ batchID: String, context: ModelContext) throws {
        let descriptor = FetchDescriptor<CaptureBatchEntity>(
            predicate: #Predicate { $0.batchID == batchID }
        )
        guard (try? context.fetchCount(descriptor)) == 0 else {
            throw CollectionValidationError.duplicateID("capture_batch", value: batchID)
        }
    }
}

/// 质量状态映射：质量门判定（Core 冻结件）→ 采集质量字段。
/// 门槛不降低：直接复用 QualityGate.decide 与分辨率门的结果。
enum CollectionQualityMapper {
    /// 质量状态字符串："pass" 或 "fail:blur,tooDark"（失败原因列表，供质量分析导出）。
    static func qualityRaw(
        decision: QualityDecision?,
        resolutionOK: Bool
    ) -> String {
        guard resolutionOK, let decision, decision.verdict == .pass else {
            var reasons: [String] = []
            if !resolutionOK {
                reasons.append("resolution")
            }
            if let decision {
                reasons.append(contentsOf: decision.failedMetrics.map(\.rawValue))
            }
            return reasons.isEmpty ? "fail" : "fail:\(reasons.joined(separator: ","))"
        }
        return "pass"
    }

    /// 是否可进入正式训练数据集：
    /// 质量达标 + 非重复 + 来源合规——三个条件缺一不可。
    /// 来源合规 = 设备直采（device），或相册导入但用户明确确认为真实现场照片
    /// （imported + sourceConfirmed）。来源记录始终保留，绝不把导入伪装成直采。
    static func isExportable(
        qualityRaw: String,
        source: CaptureSource,
        isDuplicate: Bool,
        sourceConfirmed: Bool = false
    ) -> Bool {
        guard qualityRaw == "pass", !isDuplicate else { return false }
        switch source {
        case .device:
            return true
        case .imported:
            return sourceConfirmed
        }
    }
}

/// 采集文件路径约定（存储与导出共用）。
enum CollectionPaths {
    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// 某批次的导出目录（Documents/Exports/{batchID}）。
    /// 批次删除绝不触碰此目录——已导出的 ZIP 不因原始数据删除而消失。
    static func exportsDirectory(batchID: String) -> URL {
        documentsURL.appendingPathComponent("Exports", isDirectory: true)
            .appendingPathComponent(batchID, isDirectory: true)
    }
}
