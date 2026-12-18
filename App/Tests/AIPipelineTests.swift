import Foundation
import XCTest
import CoreML
import AutoCheckCore
@testable import AutoCheckAI

/// AI 管道纯逻辑测试：输出解析器（NMS/softmax/embedding）、适配器（AI→Core）、
/// 模型注册表缺失提示、自检报告。全部 CI 可跑，无需真实模型文件。
final class AIPipelineTests: XCTestCase {
    private let classNames = ["BJ7-HINGE-L", "BJ7-HINGE-R", "unknown"]

    // MARK: - NMS 解析

    @MainActor
    func testParseNMSDetectionsBasic() throws {
        let array = try MLMultiArray(shape: [2, 7], dataType: .double)
        // 实例 0：中心(0.5,0.5) 宽高(0.2,0.2) 置信 0.9 类别 0
        array[[0, 0] as [NSNumber]] = 0.5
        array[[0, 1] as [NSNumber]] = 0.5
        array[[0, 2] as [NSNumber]] = 0.2
        array[[0, 3] as [NSNumber]] = 0.2
        array[[0, 4] as [NSNumber]] = 0.9
        array[[0, 5] as [NSNumber]] = 0
        array[[0, 6] as [NSNumber]] = 1
        // 实例 1：置信 0.1（应被阈值过滤）类别 2
        array[[1, 0] as [NSNumber]] = 0.1
        array[[1, 1] as [NSNumber]] = 0.1
        array[[1, 2] as [NSNumber]] = 0.1
        array[[1, 3] as [NSNumber]] = 0.1
        array[[1, 4] as [NSNumber]] = 0.1
        array[[1, 5] as [NSNumber]] = 2
        array[[1, 6] as [NSNumber]] = 1

        let detections = try AIOutputParser.parseNMSDetections(array: array, classNames: classNames)
        XCTAssertEqual(detections.count, 1)
        XCTAssertEqual(detections[0].className, "BJ7-HINGE-L")
        XCTAssertEqual(detections[0].confidence, 0.9, accuracy: 1e-9)
        // cx-cy-wh → xywh 左上原点转换
        XCTAssertEqual(detections[0].box.minX, 0.4, accuracy: 1e-9)
        XCTAssertEqual(detections[0].box.minY, 0.4, accuracy: 1e-9)
    }

    @MainActor
    func testParseNMSRejectsWrongShape() throws {
        let array = try MLMultiArray(shape: [2, 6], dataType: .double)
        XCTAssertThrowsError(try AIOutputParser.parseNMSDetections(array: array, classNames: classNames))
    }

    @MainActor
    func testParseNMSRejectsOutOfRangeClass() throws {
        let array = try MLMultiArray(shape: [1, 7], dataType: .double)
        array[[0, 4] as [NSNumber]] = 0.9
        array[[0, 5] as [NSNumber]] = 99 // 超出标签表
        array[[0, 6] as [NSNumber]] = 1
        XCTAssertThrowsError(try AIOutputParser.parseNMSDetections(array: array, classNames: classNames))
    }

    // MARK: - softmax 分类解析

    @MainActor
    func testParseSoftmaxCandidatesSorted() throws {
        let array = try MLMultiArray(shape: [1, 3], dataType: .double)
        array[[0, 0] as [NSNumber]] = 0.2
        array[[0, 1] as [NSNumber]] = 0.7
        array[[0, 2] as [NSNumber]] = 0.1
        let candidates = try AIOutputParser.parseSoftmaxCandidates(array: array, classNames: classNames)
        XCTAssertEqual(candidates.count, 3)
        XCTAssertEqual(candidates[0].className, "BJ7-HINGE-R") // 0.7 居首
        XCTAssertEqual(candidates[0].confidence, 0.7, accuracy: 1e-9)
    }

    // MARK: - 特征向量解析与检索

    @MainActor
    func testEmbeddingNormalizedAndSearchable() throws {
        let array = try MLMultiArray(shape: [1, 512], dataType: .double)
        array[[0, 0] as [NSNumber]] = 3.0
        array[[0, 1] as [NSNumber]] = 4.0
        let vector = try AIOutputParser.parseEmbedding(array: array)
        XCTAssertEqual(vector.count, 512)
        // L2 归一化后 (3,4,0,...) → (0.6, 0.8, 0...)
        XCTAssertEqual(vector[0], 0.6, accuracy: 0.001)
        XCTAssertEqual(vector[1], 0.8, accuracy: 0.001)

        // 检索：与自身相似度 = 1
        let matches = AIEmbeddingSearch.nearestMatches(query: vector, gallery: [vector, [Float](repeating: 0, count: 512)])
        XCTAssertEqual(matches[0].index, 0)
        XCTAssertEqual(matches[0].similarity, 1.0, accuracy: 1e-6)
    }

    @MainActor
    func testEmbeddingRejectsAllZero() throws {
        let array = try MLMultiArray(shape: [1, 512], dataType: .double)
        XCTAssertThrowsError(try AIOutputParser.parseEmbedding(array: array))
    }

    // MARK: - 适配器：AI 输出 → Core DetectionBatch

    @MainActor
    func testAdapterMapsInstancesToDetectionBatch() {
        let result = AIDetectionResult(
            instances: [
                AIInstance(
                    className: "BJ7-HINGE-L",
                    confidence: 0.92,
                    box: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
                    candidates: [
                        AICandidate(className: "BJ7-HINGE-L", confidence: 0.92),
                        AICandidate(className: "BJ7-HINGE-R", confidence: 0.05)
                    ],
                    mask: nil,
                    embedding: nil
                ),
                // 未知零件：原样透传，由规则引擎 wrongPart/extraPart 承担拒识
                AIInstance(
                    className: "unknown",
                    confidence: 0.7,
                    box: CGRect(x: 0.6, y: 0.6, width: 0.1, height: 0.1),
                    candidates: [],
                    mask: nil,
                    embedding: nil
                )
            ],
            modelVersion: "part-detector-1.0.0",
            inferenceMs: 42
        )
        let batch = AIAdapter.detectionBatch(from: result, modelVersion: "part-detector-1.0.0", isDemo: false)
        XCTAssertFalse(batch.isDemo)
        XCTAssertEqual(batch.modelVersion, "part-detector-1.0.0")
        XCTAssertEqual(batch.detections.count, 2)
        XCTAssertEqual(batch.detections[0].partID.rawValue, "BJ7-HINGE-L")
        XCTAssertEqual(batch.detections[0].box.x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(batch.detections[0].candidates.count, 2)
        XCTAssertEqual(batch.detections[1].partID.rawValue, "unknown")
    }

    // MARK: - 注册表：模型缺失提示

    @MainActor
    func testRegistryMissingEntityThrowsModelNotInstalled() {
        XCTAssertThrowsError(try ModelRegistry.shared.load(named: AIModelCatalog.detectorName, entities: [])) { error in
            guard case AIInferenceError.modelNotInstalled(let name) = error else {
                return XCTFail("应为 modelNotInstalled，实际 \(error)")
            }
            XCTAssertEqual(name, AIModelCatalog.detectorName)
        }
    }

    @MainActor
    func testRegistryEntityWithoutBundleFileThrowsLoadFailed() {
        // 登记存在（installedAt 非空）但 Bundle 无模型文件 → 加载失败明确提示
        let entity = MLModelInfoEntity(name: AIModelCatalog.detectorName, version: "1.0.0", installedAt: Date())
        XCTAssertThrowsError(try ModelRegistry.shared.load(named: AIModelCatalog.detectorName, entities: [entity])) { error in
            guard case AIInferenceError.modelLoadFailed(let name, _) = error else {
                return XCTFail("应为 modelLoadFailed，实际 \(error)")
            }
            XCTAssertEqual(name, AIModelCatalog.detectorName)
        }
    }

    // MARK: - 自检

    @MainActor
    func testSelfTestReportsMissingModelWithoutTestImage() async {
        let report = await AIInferenceSelfTest.run(entities: [], testImage: nil)
        XCTAssertEqual(report.modelStatus[AIModelCatalog.detectorName], false)
        XCTAssertFalse(report.testImagesAvailable)
        XCTAssertFalse(report.detectionRan)
        XCTAssertEqual(report.messageKey, "ai.selfTest.modelMissing")
    }
}
