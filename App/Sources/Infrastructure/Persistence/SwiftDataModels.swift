import Foundation
import SwiftData

// SwiftData 实体。约定（详见 Docs/architecture.md 第 6 节）：
// - 字段只用原始值（String/Data/Date/Int/Bool）；复杂结构以 JSON Data 快照入库
// - 关系必须声明 inverse；删除规则显式声明
// - 图片存磁盘，DB 只存相对路径（iOS 重装后容器 UUID 变化，绝对路径必断）

/// 用户（阶段一为本地模拟登录，不接真实鉴权）
@Model
final class UserEntity {
    @Attribute(.unique) var username: String
    var displayName: String
    /// "operator"（操作工）/ "inspector"（质检员）
    var roleRaw: String
    var createdAt: Date

    init(username: String, displayName: String, roleRaw: String, createdAt: Date = Date()) {
        self.username = username
        self.displayName = displayName
        self.roleRaw = roleRaw
        self.createdAt = createdAt
    }
}

/// 车型
@Model
final class VehicleModelEntity {
    @Attribute(.unique) var code: String
    var nameEn: String
    var nameZh: String
    /// 类别：body（白车身）/ assembly（总装）
    var categoryRaw: String
    var isActive: Bool
    @Relationship(deleteRule: .cascade, inverse: \PartEntity.vehicleModels)
    var parts: [PartEntity] = []

    init(code: String, nameEn: String, nameZh: String, categoryRaw: String = "body", isActive: Bool = true) {
        self.code = code
        self.nameEn = nameEn
        self.nameZh = nameZh
        self.categoryRaw = categoryRaw
        self.isActive = isActive
    }
}

/// 零件（零件库条目）
@Model
final class PartEntity {
    @Attribute(.unique) var partIDRaw: String
    var nameEn: String
    var nameZh: String
    /// 类别：hinge / clip / sensor / harness ...
    var categoryRaw: String
    /// 零件库示意图 SF Symbol 名
    var symbolName: String
    var vehicleModels: [VehicleModelEntity] = []

    init(partIDRaw: String, nameEn: String, nameZh: String, categoryRaw: String, symbolName: String) {
        self.partIDRaw = partIDRaw
        self.nameEn = nameEn
        self.nameZh = nameZh
        self.categoryRaw = categoryRaw
        self.symbolName = symbolName
    }
}

/// 规则集（AssemblyRuleSet + RuleEngineConfig 的 JSON 快照，Core 格式）
@Model
final class RuleSetEntity {
    /// 唯一标识 "车型代号@版本号"（同一版本号可被不同车型使用）
    @Attribute(.unique) var identifier: String
    var vehicleModelCode: String
    var version: String
    /// Core AssemblyRuleSet 的 JSON（含阈值配置），由 Core 解码器校验
    var payloadJSON: Data
    var isActive: Bool
    var createdAt: Date

    init(identifier: String, vehicleModelCode: String, version: String, payloadJSON: Data, isActive: Bool, createdAt: Date = Date()) {
        self.identifier = identifier
        self.vehicleModelCode = vehicleModelCode
        self.version = version
        self.payloadJSON = payloadJSON
        self.isActive = isActive
        self.createdAt = createdAt
    }
}

/// 模型版本登记（模型版本管理的唯一事实源）
@Model
final class MLModelInfoEntity {
    @Attribute(.unique) var name: String
    var version: String
    var sha256: String
    /// 内置模型文件名；nil = 未内置/未接入
    var bundleFileName: String?
    var inputWidth: Int
    var inputHeight: Int
    var supportedVehicleCodes: [String]
    var installedAt: Date?
    /// 演示模型标记（与 DetectionBatch.isDemo 双重标记，杜绝混入真实统计）
    var isDemo: Bool

    init(
        name: String,
        version: String,
        sha256: String = "",
        bundleFileName: String? = nil,
        inputWidth: Int = 0,
        inputHeight: Int = 0,
        supportedVehicleCodes: [String] = [],
        installedAt: Date? = nil,
        isDemo: Bool = false
    ) {
        self.name = name
        self.version = version
        self.sha256 = sha256
        self.bundleFileName = bundleFileName
        self.inputWidth = inputWidth
        self.inputHeight = inputHeight
        self.supportedVehicleCodes = supportedVehicleCodes
        self.installedAt = installedAt
        self.isDemo = isDemo
    }
}

/// 检测记录（检测完成才插入，中断不产生半截记录）
@Model
final class InspectionRecordEntity {
    var inspectionID: UUID
    var createdAt: Date
    var vehicleModelCode: String
    /// InspectionVerdict.rawValue
    var verdictRaw: String
    var ruleSetVersion: String
    var modelVersion: String
    /// 演示模式标记（历史页渲染"演示"章）
    var isDemo: Bool
    /// 原图相对路径（相对 Application Support 目录，如 "Inspections/<uuid>.jpg"）
    var imageRelativePath: String
    var thumbnailRelativePath: String?
    /// InspectionRecordEnvelope JSON 完整快照（历史页直接读快照渲染）
    var resultJSON: Data
    var note: String?

    init(
        inspectionID: UUID,
        createdAt: Date = Date(),
        vehicleModelCode: String,
        verdictRaw: String,
        ruleSetVersion: String,
        modelVersion: String,
        isDemo: Bool,
        imageRelativePath: String,
        thumbnailRelativePath: String? = nil,
        resultJSON: Data,
        note: String? = nil
    ) {
        self.inspectionID = inspectionID
        self.createdAt = createdAt
        self.vehicleModelCode = vehicleModelCode
        self.verdictRaw = verdictRaw
        self.ruleSetVersion = ruleSetVersion
        self.modelVersion = modelVersion
        self.isDemo = isDemo
        self.imageRelativePath = imageRelativePath
        self.thumbnailRelativePath = thumbnailRelativePath
        self.resultJSON = resultJSON
        self.note = note
    }
}
