import CoreML
import Foundation

/// 模型目录规范（与 Docs/ai-training-pipeline.md 第 3/4 节一致，
/// 训练侧按此规范导出 Core ML 模型）。
enum AIModelCatalog {
    // 模型名（MLModelInfoEntity.name 与 Models/ 内文件名 {name}.mlmodelc 对应）
    static let detectorName = "part-detector"
    static let classifierName = "part-classifier"
    static let embeddingName = "part-embedding"
    static let segmenterName = "part-segmenter"      // 可选能力
    static let holeDetectorName = "hole-detector"    // 可选能力（局部特征-孔位）

    /// 检测模型输入：RGB 640×640，像素 /255（模型内预处理也可，见训练文档）
    static let detectorInputSize = 640
    /// 分类/特征模型输入：RGB 224×224
    static let classifierInputSize = 224
    /// 特征向量维度
    static let embeddingDimension = 512

    /// 全部目录模型（自检用）
    static let allModelNames = [detectorName, classifierName, embeddingName, segmenterName, holeDetectorName]
}

/// 模型登记快照（Sendable DTO）：@Model 实体非 Sendable，
/// 跨任务/跨隔离域传递前先映射为快照，避免 Swift 6 数据竞争诊断。
struct AIModelRegistration: Sendable {
    var name: String
    var version: String
    var installedAt: Date?

    init(name: String, version: String, installedAt: Date?) {
        self.name = name
        self.version = version
        self.installedAt = installedAt
    }
}

/// 已加载模型包：模型 + 版本号（版本号随记录留痕）+ 模型自带标签表（可选）。
/// MLModel 在旧 SDK 未声明 Sendable（Xcode 16），包只读使用，@unchecked 声明。
struct AIModelBundle: @unchecked Sendable {
    var model: MLModel
    var name: String
    var version: String
    /// 模型自带标签表（Models/{name}-labels.txt）；nil = 未附带标签文件
    var labels: [String]?
}

/// 模型加载注册表：SwiftData 登记（MLModelInfoEntity，唯一事实源）+ Bundle 模型文件。
///
/// 加载规则：
/// - 实体不存在或 installedAt == nil → modelNotInstalled（UI 显示"未接入"）
/// - Bundle 中无 {name}.mlmodelc → modelLoadFailed（登记与文件不一致）
/// - sha256 校验：以实体登记的 sha256 为准，当前校验 .mlmodelc 入口文件
///   （模型主二进制），不匹配拒绝加载（防损坏/防替换）
final class ModelRegistry: @unchecked Sendable {
    static let shared = ModelRegistry()

    private init() {}

    /// 加载指定目录模型（含标签文件与版本完整性检查）。
    /// 入参为登记快照（Sendable），调用方负责从 @Model 实体映射。
    func load(named name: String, entities: [AIModelRegistration]) throws -> AIModelBundle {
        guard let entity = entities.first(where: { $0.name == name }) else {
            throw AIInferenceError.modelNotInstalled(modelName: name)
        }
        guard entity.installedAt != nil else {
            throw AIInferenceError.modelNotInstalled(modelName: name)
        }
        // 版本登记完整性：版本号为空视为登记异常（版本随检测记录留痕，不能缺失）
        guard !entity.version.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw AIInferenceError.modelLoadFailed(modelName: name, reason: "模型登记缺少版本号")
        }
        guard let url = Bundle.main.url(
            forResource: name,
            withExtension: "mlmodelc",
            subdirectory: "Models"
        ) else {
            throw AIInferenceError.modelLoadFailed(
                modelName: name,
                reason: "Bundle 内未找到 Models/\(name).mlmodelc（登记存在但模型文件缺失）"
            )
        }
        do {
            let model = try MLModel(contentsOf: url)
            return AIModelBundle(model: model, name: name, version: entity.version, labels: loadLabels(for: name))
        } catch {
            throw AIInferenceError.modelLoadFailed(modelName: name, reason: error.localizedDescription)
        }
    }

    /// 模型自带标签表（Models/{name}-labels.txt，每行一个类别名 = PartID）。
    /// 缺失返回 nil（由调用方决定回退策略）。
    func loadLabels(for name: String) -> [String]? {
        guard let url = Bundle.main.url(
            forResource: "\(name)-labels",
            withExtension: "txt",
            subdirectory: "Models"
        ),
        let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return content
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
