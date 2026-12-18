import CoreML
import Foundation
import Vision

/// AI 推理错误（全部带用户可读信息）。
enum AIInferenceError: Error, Equatable {
    /// 模型未接入（登记不存在或未安装）
    case modelNotInstalled(modelName: String)
    /// 模型加载失败（文件缺失/损坏/校验失败）
    case modelLoadFailed(modelName: String, reason: String)
    /// 该服务不支持此能力（模型未部署对应头）
    case capabilityUnsupported(String)
    /// 推理执行失败
    case inferenceFailed(String)
    /// 模型输出不符合规范（形状/数值异常）
    case invalidOutput(String)
}

/// 能力集：一个模型服务可以只支持部分能力（如仅检测），协议方法按能力降级。
struct AICapabilities: OptionSet, Sendable {
    let rawValue: Int
    static let detection = AICapabilities(rawValue: 1 << 0)
    static let segmentation = AICapabilities(rawValue: 1 << 1)
    static let classification = AICapabilities(rawValue: 1 << 2)
    static let embedding = AICapabilities(rawValue: 1 << 3)
    static let contours = AICapabilities(rawValue: 1 << 4)
}

/// 型号候选（细分类输出的一项）。
struct AICandidate: Equatable, Sendable {
    var className: String
    var confidence: Double
}

/// 单实例结果。坐标统一规范（见 Docs/ai-training-pipeline.md 第 3 节）：
/// 边界框为归一化 [0,1]、**左上原点**（与 Core 的 BoundingBox 一致）；
/// Vision 原生 API 为左下原点，需在服务实现内转换。
struct AIInstance: Equatable, Sendable {
    var className: String
    var confidence: Double
    var box: CGRect
    var candidates: [AICandidate]
    /// 实例分割掩码（模型支持时；相对实例框的 mask 值，长度 = 模型定义）
    var mask: [Float]?
    /// 特征向量（特征提取模型输出，用于相似度检索）
    var embedding: [Float]?
}

/// 检测输出批次（含三段耗时：预处理/推理/后处理，自检与性能监控用）。
struct AIDetectionResult: Equatable, Sendable {
    var instances: [AIInstance]
    var modelVersion: String
    /// 预处理耗时（像素缓冲创建/裁剪），由调用方填写
    var preprocessMs: Double
    /// 模型推理耗时（model.prediction）
    var inferenceMs: Double
    /// 后处理耗时（输出解析）
    var postprocessMs: Double
}

/// 轮廓（局部特征-结构：Vision 实现，无需训练真实可用）。
struct AIContour: Equatable, Sendable {
    /// 归一化轮廓点（左下原点，Vision 约定，仅用于 UI 展示）
    var normalizedPoints: [CGPoint]
    var pointCount: Int
    var aspectRatio: Double
}

/// AI 推理服务协议：可替换的模型后端（Core ML 检测/分类/特征、Vision 轮廓等）。
///
/// 设计约定：
/// - 服务实例 = 一个已加载的模型版本（serviceID + modelVersion 双标识，逐条留痕）
/// - 不支持的能力抛 capabilityUnsupported，绝不静默伪造
/// - 模型缺失/加载失败抛明确错误，由 UI 提示（绝不回退为模拟数据冒充真实识别）
/// - 演示模式（ScriptedDemoDetectionService）是 Core 层的另一 DetectionService 实现，
///   与本协议完全独立，UI 上以 isDemo 横幅区分
protocol AIInferenceService: Sendable {
    var serviceID: String { get }
    var modelVersion: String { get }
    var capabilities: AICapabilities { get }

    /// 多目标零件检测（+ 可选分割）
    func detect(in pixelBuffer: CVPixelBuffer) async throws -> AIDetectionResult

    /// 相似零件细分类（输入为实例裁剪图，输出类别概率候选 top-K）
    func classify(crop: CVPixelBuffer) async throws -> [AICandidate]

    /// 特征向量提取（相似度检索：cosine）
    func embed(image: CVPixelBuffer) async throws -> [Float]

    /// 局部特征-轮廓/结构（Vision 实现）
    func contours(in pixelBuffer: CVPixelBuffer) async throws -> [AIContour]
}

// 默认实现：不支持的能力明确抛错（全部四种能力一致——协议边界要求，
// 任何未实现的能力都必须报错而非静默）
extension AIInferenceService {
    func detect(in pixelBuffer: CVPixelBuffer) async throws -> AIDetectionResult {
        throw AIInferenceError.capabilityUnsupported("\(serviceID) 不支持检测")
    }

    func classify(crop: CVPixelBuffer) async throws -> [AICandidate] {
        throw AIInferenceError.capabilityUnsupported("\(serviceID) 不支持细分类")
    }

    func embed(image: CVPixelBuffer) async throws -> [Float] {
        throw AIInferenceError.capabilityUnsupported("\(serviceID) 不支持特征提取")
    }

    func contours(in pixelBuffer: CVPixelBuffer) async throws -> [AIContour] {
        throw AIInferenceError.capabilityUnsupported("\(serviceID) 不支持轮廓提取")
    }
}
