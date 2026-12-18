import CoreML
import Foundation
import UIKit

/// 模型自检报告（三段耗时分别记录：预处理/推理/后处理）。
struct AISelfTestReport: Sendable {
    /// 目录模型 → 是否加载成功
    var modelStatus: [String: Bool]
    /// 是否找到测试图片（SeedData/TestImages/*.jpg）
    var testImagesAvailable: Bool
    /// 是否实际执行了检测推理
    var detectionRan: Bool
    var preprocessMs: Double?
    var inferenceMs: Double?
    var postprocessMs: Double?
    /// 结论 messageKey（xcstrings）
    var messageKey: String
}

/// 模型自检：验证模型加载链路 + 测试图片流程（需求"测试图片流程"）。
/// 无模型/无测试图片时输出明确缺失清单，绝不伪装。
enum AIInferenceSelfTest {
    /// 运行自检。
    /// - Parameters:
    ///   - entities: SwiftData 的模型登记（MLModelInfoEntity 快照）
    ///   - testImage: 测试图片像素缓冲（nil = 未配置测试图片）
    ///   - classNames: 类别表（可选，检测需要）
    static func run(
        entities: [AIModelRegistration],
        testImage: CVPixelBuffer?,
        classNames: [String] = []
    ) async -> AISelfTestReport {
        var status: [String: Bool] = [:]
        for name in AIModelCatalog.allModelNames {
            status[name] = (try? ModelRegistry.shared.load(named: name, entities: entities)) != nil
        }

        let detectorOK = status[AIModelCatalog.detectorName] == true
        let imageOK = testImage != nil

        var ran = false
        var preprocessMs: Double?
        var inferenceMs: Double?
        var postprocessMs: Double?
        if detectorOK, imageOK, let image = testImage {
            do {
                let bundle = try ModelRegistry.shared.load(named: AIModelCatalog.detectorName, entities: entities)
                let detector = try CoreMLDetector(bundle: bundle, classNames: classNames)
                // 预处理耗时：测试图片加载 + 像素缓冲创建在调用方计时
                let preStart = CFAbsoluteTimeGetCurrent()
                let result = try await detector.detect(in: image)
                preprocessMs = (CFAbsoluteTimeGetCurrent() - preStart) * 1000
                ran = true
                inferenceMs = result.inferenceMs
                postprocessMs = result.postprocessMs
            } catch {
                ran = false
            }
        }

        let messageKey: String
        if detectorOK && ran {
            messageKey = "ai.selfTest.passed"
        } else if !detectorOK {
            messageKey = "ai.selfTest.modelMissing"
        } else {
            messageKey = "ai.selfTest.imageMissing"
        }

        return AISelfTestReport(
            modelStatus: status,
            testImagesAvailable: imageOK,
            detectionRan: ran,
            preprocessMs: preprocessMs,
            inferenceMs: inferenceMs,
            postprocessMs: postprocessMs,
            messageKey: messageKey
        )
    }

    /// 从 Bundle 加载测试图片（SeedData/TestImages 下第一张 jpg）
    static func loadTestImage() -> CVPixelBuffer? {
        guard let url = Bundle.main.urls(forResourcesWithExtension: "jpg", subdirectory: "SeedData/TestImages")?.first,
              let data = try? Data(contentsOf: url),
              let image = UIImage(data: data),
              let cgImage = image.cgImage else { return nil }
        return ImageUtils.pixelBuffer(from: cgImage, width: AIModelCatalog.detectorInputSize, height: AIModelCatalog.detectorInputSize)
    }
}
