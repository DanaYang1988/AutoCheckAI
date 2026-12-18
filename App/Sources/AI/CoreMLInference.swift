import CoreML
import Foundation
import Vision

/// Core ML 多目标检测服务（YOLO 系模型）。
/// 输出规范：内置 NMS 输出 [N, 7]（见 AIOutputParser），类别名即 PartID（与规则集一致）。
/// 未知零件拒识：模型类别表中包含 "unknown" 类或直接不包含该零件时，
/// 由规则引擎的外来件逻辑（wrongPart/extraPart）承担拒识语义。
final class CoreMLDetector: AIInferenceService, @unchecked Sendable {
    let serviceID = AIModelCatalog.detectorName
    let modelVersion: String
    var capabilities: AICapabilities { [.detection] }

    private let model: MLModel
    private let classNames: [String]

    /// - Parameters:
    ///   - bundle: 已加载模型包（ModelRegistry）
    ///   - classNames: 类别表（PartID 字符串，顺序与训练导出一致；模型包内标签文件缺失时由调用方提供）
    init(bundle: AIModelBundle, classNames: [String]? = nil) throws {
        model = bundle.model
        modelVersion = "\(bundle.name)-\(bundle.version)"
        // 类别表优先取调用方注入（规则集零件清单），保证与规则集 PartID 一致
        self.classNames = classNames ?? []
    }

    func detect(in pixelBuffer: CVPixelBuffer) async throws -> AIDetectionResult {
        guard !classNames.isEmpty else {
            throw AIInferenceError.invalidOutput("检测器未注入类别表（classNames 为空）")
        }
        do {
            let provider = try MLDictionaryFeatureProvider(dictionary: [
                "image": MLFeatureValue(pixelBuffer: pixelBuffer)
            ])
            let output = try model.prediction(from: provider)
            let feature = output.featureValue(for: "coordinates") // 输出名见训练文档第 4 节
            guard let array = feature?.multiArrayValue else {
                throw AIInferenceError.invalidOutput("检测输出缺少 coordinates 特征")
            }
            let start = CFAbsoluteTimeGetCurrent()
            let detections = try AIOutputParser.parseNMSDetections(array: array, classNames: classNames)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000

            let instances = detections.map { detection in
                AIInstance(
                    className: detection.className,
                    confidence: detection.confidence,
                    box: detection.box,
                    candidates: [AICandidate(className: detection.className, confidence: detection.confidence)],
                    mask: nil,
                    embedding: nil
                )
            }
            return AIDetectionResult(instances: instances, modelVersion: modelVersion, inferenceMs: elapsed)
        } catch let error as AIInferenceError {
            throw error
        } catch {
            throw AIInferenceError.inferenceFailed("检测推理失败：\(error.localizedDescription)")
        }
    }
}

/// Core ML 相似件细分类服务。
/// 输出规范：softmax 概率 [1, C]；输入：实例裁剪 224×224（ImageUtils.crop）。
final class CoreMLClassifier: AIInferenceService, @unchecked Sendable {
    let serviceID = AIModelCatalog.classifierName
    let modelVersion: String
    var capabilities: AICapabilities { [.classification] }

    private let model: MLModel
    private let classNames: [String]

    init(bundle: AIModelBundle, classNames: [String]) throws {
        model = bundle.model
        modelVersion = "\(bundle.name)-\(bundle.version)"
        guard !classNames.isEmpty else {
            throw AIInferenceError.invalidOutput("分类器未注入类别表")
        }
        self.classNames = classNames
    }

    func classify(crop: CVPixelBuffer) async throws -> [AICandidate] {
        do {
            let provider = try MLDictionaryFeatureProvider(dictionary: [
                "image": MLFeatureValue(pixelBuffer: crop)
            ])
            let output = try model.prediction(from: provider)
            guard let array = output.featureValue(for: "probs")?.multiArrayValue else {
                throw AIInferenceError.invalidOutput("分类输出缺少 probs 特征")
            }
            return try AIOutputParser.parseSoftmaxCandidates(array: array, classNames: classNames)
        } catch let error as AIInferenceError {
            throw error
        } catch {
            throw AIInferenceError.inferenceFailed("分类推理失败：\(error.localizedDescription)")
        }
    }
}

/// Core ML 特征提取服务（相似度检索）。
/// 输出规范：[1, 512] L2 归一化向量（点积即 cosine 相似度）。
final class CoreMLEmbedding: AIInferenceService, @unchecked Sendable {
    let serviceID = AIModelCatalog.embeddingName
    let modelVersion: String
    var capabilities: AICapabilities { [.embedding] }

    private let model: MLModel

    init(bundle: AIModelBundle) {
        model = bundle.model
        modelVersion = "\(bundle.name)-\(bundle.version)"
    }

    func embed(image: CVPixelBuffer) async throws -> [Float] {
        do {
            let provider = try MLDictionaryFeatureProvider(dictionary: [
                "image": MLFeatureValue(pixelBuffer: image)
            ])
            let output = try model.prediction(from: provider)
            guard let array = output.featureValue(for: "embedding")?.multiArrayValue else {
                throw AIInferenceError.invalidOutput("特征输出缺少 embedding 特征")
            }
            return try AIOutputParser.parseEmbedding(array: array)
        } catch let error as AIInferenceError {
            throw error
        } catch {
            throw AIInferenceError.inferenceFailed("特征提取失败：\(error.localizedDescription)")
        }
    }
}
