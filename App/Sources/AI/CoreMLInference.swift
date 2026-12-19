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
    ///   - bundle: 已加载模型包（ModelRegistry，含可选自带标签表）
    ///   - classNames: 调用方注入的类别表（规则集零件清单 + unknown）。
    ///     模型自带标签文件存在时以它为准并校验覆盖规则集全部零件（版本/契约不匹配即报错）。
    init(bundle: AIModelBundle, classNames: [String]? = nil) throws {
        model = bundle.model
        modelVersion = "\(bundle.name)-\(bundle.version)"
        let injected = classNames ?? []
        if let bundledLabels = bundle.labels {
            // 模型自带标签为准；校验规则集零件全覆盖（unknown 类除外）
            let required = injected.filter { $0 != "unknown" }
            try AIOutputParser.verifyLabelCoverage(modelLabels: bundledLabels, requiredPartIDs: required)
            self.classNames = bundledLabels
        } else {
            // 无标签文件：回退注入类别表（记录日志，真机验收清单跟进）
            print("[AutoCheckAI] 模型未附带标签文件，使用规则集注入类别表（\(injected.count) 类）")
            guard !injected.isEmpty else {
                throw AIInferenceError.invalidOutput("检测器未注入类别表且模型无标签文件")
            }
            self.classNames = injected
        }
    }

    func detect(in pixelBuffer: CVPixelBuffer) async throws -> AIDetectionResult {
        guard !classNames.isEmpty else {
            throw AIInferenceError.invalidOutput("检测器未注入类别表（classNames 为空）")
        }
        do {
            let provider = try MLDictionaryFeatureProvider(dictionary: [
                "image": MLFeatureValue(pixelBuffer: pixelBuffer)
            ])
            // 推理耗时：model.prediction 单独计时（预处理在调用方，后处理在解析）
            let inferenceStart = CFAbsoluteTimeGetCurrent()
            let output = try await model.prediction(from: provider)
            let inferenceMs = (CFAbsoluteTimeGetCurrent() - inferenceStart) * 1000

            // 输出名契约：v1 = "coordinates"（ultralytics Core ML 内置 NMS）；
            // v2 = "output0"（ONNX End2End NMS → Core ML 转换）
            let feature = output.featureValue(for: "coordinates") ?? output.featureValue(for: "output0")
            guard let array = feature?.multiArrayValue else {
                throw AIInferenceError.invalidOutput("检测输出缺少 coordinates/output0 特征")
            }
            let postStart = CFAbsoluteTimeGetCurrent()
            let detections = try AIOutputParser.parseNMSDetections(array: array, classNames: classNames)
            let postprocessMs = (CFAbsoluteTimeGetCurrent() - postStart) * 1000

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
            return AIDetectionResult(
                instances: instances,
                modelVersion: modelVersion,
                preprocessMs: 0, // 预处理发生在调用方（ImageUtils），由调用方填写
                inferenceMs: inferenceMs,
                postprocessMs: postprocessMs
            )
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
        let injected = classNames
        guard !injected.isEmpty else {
            throw AIInferenceError.invalidOutput("分类器未注入类别表")
        }
        if let bundledLabels = bundle.labels {
            // 与检测器同规则：模型自带标签为准，校验覆盖规则集全部零件（unknown 类除外）
            let required = injected.filter { $0 != "unknown" }
            try AIOutputParser.verifyLabelCoverage(modelLabels: bundledLabels, requiredPartIDs: required)
            self.classNames = bundledLabels
        } else {
            print("[AutoCheckAI] 分类器未附带标签文件，使用规则集注入类别表（\(injected.count) 类）")
            self.classNames = injected
        }
    }

    func classify(crop: CVPixelBuffer) async throws -> [AICandidate] {
        do {
            let provider = try MLDictionaryFeatureProvider(dictionary: [
                "image": MLFeatureValue(pixelBuffer: crop)
            ])
            let output = try await model.prediction(from: provider)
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
            let output = try await model.prediction(from: provider)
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
