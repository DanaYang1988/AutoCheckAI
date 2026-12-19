import Foundation
import XCTest
import CoreML
import AutoCheckCore
@testable import AutoCheckAI

/// AI 管道纯逻辑测试：输出解析器（NMS/softmax/embedding）、适配器（AI→Core）、
/// 模型注册表缺失提示、自检报告。全部 CI 可跑，无需真实模型文件。
final class AIPipelineTests: XCTestCase {
    private let classNames = ["BJ7-HINGE-L", "BJ7-HINGE-R", "unknown"]

    /// MLMultiArray 未初始化单元格含垃圾位（可能为 NaN），测试须显式填充：
    /// 构造全零数组后再定点注入目标值
    @MainActor
    private func zeroArray(shape: [Int]) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: .double)
        for i in 0..<array.count {
            array[i] = NSNumber(value: 0.0)
        }
        return array
    }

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
        // 5 列既不是 v1(7) 也不是 v2(6) → 拒绝
        let array = try MLMultiArray(shape: [2, 5], dataType: .double)
        XCTAssertThrowsError(try AIOutputParser.parseNMSDetections(array: array, classNames: classNames))
    }

    // MARK: - 契约 v2：[N, 6]（ONNX End2End NMS → Core ML）

    @MainActor
    func testParseNMSV2SixColumns() throws {
        let array = try MLMultiArray(shape: [1, 6], dataType: .double)
        array[[0, 0] as [NSNumber]] = 0.5
        array[[0, 1] as [NSNumber]] = 0.5
        array[[0, 2] as [NSNumber]] = 0.2
        array[[0, 3] as [NSNumber]] = 0.2
        array[[0, 4] as [NSNumber]] = 0.9
        array[[0, 5] as [NSNumber]] = 1
        let detections = try AIOutputParser.parseNMSDetections(array: array, classNames: classNames)
        XCTAssertEqual(detections.count, 1)
        XCTAssertEqual(detections[0].className, "BJ7-HINGE-R")
        XCTAssertEqual(detections[0].box.minX, 0.4, accuracy: 1e-9)
    }

    @MainActor
    func testParseNMSV2RejectsNaN() throws {
        let array = try MLMultiArray(shape: [1, 6], dataType: .double)
        array[[0, 4] as [NSNumber]] = NSNumber(value: Double.nan)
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
        let array = try zeroArray(shape: [1, 512])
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
        let array = try zeroArray(shape: [1, 512])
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
            preprocessMs: 5,
            inferenceMs: 42,
            postprocessMs: 1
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

    @MainActor
    func testAdapterUnmapsLetterboxedBoxes() {
        // 原图 1280×960 → 640×640 画布：scale=0.5，dx=0，dy=(640-480)/2=80
        let geometry = ImageUtils.letterbox(imageWidth: 1280, imageHeight: 960, targetWidth: 640, targetHeight: 640)
        XCTAssertEqual(geometry.scale, 0.5, accuracy: 1e-9)
        XCTAssertEqual(geometry.dx, 0, accuracy: 1e-9)
        XCTAssertEqual(geometry.dy, 80, accuracy: 1e-9)

        // 画布内一个框（贴入区域中央附近）→ 反变换回原图归一化坐标
        let result = AIDetectionResult(
            instances: [
                AIInstance(
                    className: "111",
                    confidence: 0.9,
                    box: CGRect(x: 0.25, y: 0.3, width: 0.5, height: 0.4),
                    candidates: [],
                    mask: nil,
                    embedding: nil
                )
            ],
            modelVersion: "part-detector-0.1.0-pilot",
            preprocessMs: 0,
            inferenceMs: 0,
            postprocessMs: 0
        )
        let batch = AIAdapter.detectionBatch(
            from: result,
            modelVersion: "part-detector-0.1.0-pilot",
            isDemo: false,
            letterbox: geometry,
            imageWidth: 1280,
            imageHeight: 960
        )
        XCTAssertEqual(batch.detections.count, 1)
        // px = (0.25*640-0)/0.5 = 320 → 320/1280 = 0.25
        XCTAssertEqual(batch.detections[0].box.x, 0.25, accuracy: 1e-9)
        // py = (0.3*640-80)/0.5 = 224 → 224/960 ≈ 0.23333
        XCTAssertEqual(batch.detections[0].box.y, 224.0 / 960.0, accuracy: 1e-9)
        // pw = 0.5*640/0.5 = 640 → 640/1280 = 0.5
        XCTAssertEqual(batch.detections[0].box.width, 0.5, accuracy: 1e-9)
        // ph = 0.4*640/0.5 = 512 → 512/960 ≈ 0.53333
        XCTAssertEqual(batch.detections[0].box.height, 512.0 / 960.0, accuracy: 1e-9)
    }

    @MainActor
    func testAdapterClampsBoxesOutsideLetterboxedRegion() {
        // 模型框超出贴入区域（落在灰条上）→ 钳制到原图 [0,1]，不产生负坐标
        let geometry = ImageUtils.letterbox(imageWidth: 1280, imageHeight: 960, targetWidth: 640, targetHeight: 640)
        let result = AIDetectionResult(
            instances: [
                AIInstance(
                    className: "111",
                    confidence: 0.9,
                    box: CGRect(x: -0.2, y: -0.2, width: 2.0, height: 2.0),
                    candidates: [],
                    mask: nil,
                    embedding: nil
                )
            ],
            modelVersion: "m",
            preprocessMs: 0,
            inferenceMs: 0,
            postprocessMs: 0
        )
        let batch = AIAdapter.detectionBatch(
            from: result, modelVersion: "m", isDemo: false,
            letterbox: geometry, imageWidth: 1280, imageHeight: 960
        )
        let box = batch.detections[0].box
        XCTAssertEqual(box.x, 0, accuracy: 1e-9)
        XCTAssertEqual(box.y, 0, accuracy: 1e-9)
        XCTAssertEqual(box.width, 1, accuracy: 1e-9)
        XCTAssertEqual(box.height, 1, accuracy: 1e-9)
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
        let entity = AIModelRegistration(name: AIModelCatalog.detectorName, version: "1.0.0", installedAt: Date())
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

    // MARK: - 异常数值防护（NaN/Inf/负尺寸/空输出）

    @MainActor
    func testParseNMSRejectsNaNValues() throws {
        let array = try zeroArray(shape: [1, 7])
        array[[0, 0] as [NSNumber]] = NSNumber(value: Double.nan) // cx = NaN
        array[[0, 1] as [NSNumber]] = 0.5
        array[[0, 2] as [NSNumber]] = 0.2
        array[[0, 3] as [NSNumber]] = 0.2
        array[[0, 4] as [NSNumber]] = 0.9
        array[[0, 5] as [NSNumber]] = 0
        array[[0, 6] as [NSNumber]] = 1
        XCTAssertThrowsError(try AIOutputParser.parseNMSDetections(array: array, classNames: classNames))
    }

    @MainActor
    func testParseNMSRejectsInfinityConfidence() throws {
        let array = try zeroArray(shape: [1, 7])
        array[[0, 0] as [NSNumber]] = 0.5
        array[[0, 1] as [NSNumber]] = 0.5
        array[[0, 2] as [NSNumber]] = 0.2
        array[[0, 3] as [NSNumber]] = 0.2
        array[[0, 4] as [NSNumber]] = NSNumber(value: Double.infinity)
        array[[0, 5] as [NSNumber]] = 0
        array[[0, 6] as [NSNumber]] = 1
        XCTAssertThrowsError(try AIOutputParser.parseNMSDetections(array: array, classNames: classNames))
    }

    @MainActor
    func testParseNMSRejectsNegativeSize() throws {
        let array = try zeroArray(shape: [1, 7])
        array[[0, 0] as [NSNumber]] = 0.5
        array[[0, 1] as [NSNumber]] = 0.5
        array[[0, 2] as [NSNumber]] = -0.2 // 负宽
        array[[0, 3] as [NSNumber]] = 0.2
        array[[0, 4] as [NSNumber]] = 0.9
        array[[0, 5] as [NSNumber]] = 0
        array[[0, 6] as [NSNumber]] = 1
        XCTAssertThrowsError(try AIOutputParser.parseNMSDetections(array: array, classNames: classNames))
    }

    @MainActor
    func testParseNMSEmptyOutputReturnsEmpty() throws {
        let array = try MLMultiArray(shape: [0, 7], dataType: .double)
        let detections = try AIOutputParser.parseNMSDetections(array: array, classNames: classNames)
        XCTAssertTrue(detections.isEmpty)
    }

    @MainActor
    func testParseSoftmaxRejectsInvalidDistribution() throws {
        // 概率和 5.0 ≠ 1 → 不是有效 softmax 分布，拒绝
        let array = try MLMultiArray(shape: [1, 3], dataType: .double)
        array[[0, 0] as [NSNumber]] = 3.0
        array[[0, 1] as [NSNumber]] = 1.5
        array[[0, 2] as [NSNumber]] = 0.5
        XCTAssertThrowsError(try AIOutputParser.parseSoftmaxCandidates(array: array, classNames: classNames))
    }

    @MainActor
    func testParseEmbeddingRejectsNaN() throws {
        let array = try MLMultiArray(shape: [1, 512], dataType: .double)
        array[[0, 0] as [NSNumber]] = NSNumber(value: Double.nan)
        XCTAssertThrowsError(try AIOutputParser.parseEmbedding(array: array))
    }

    // MARK: - 标签覆盖校验（模型与规则集版本一致性）

    @MainActor
    func testLabelCoveragePassesWhenAllPartsPresent() throws {
        let modelLabels = ["BJ7-HINGE-L", "BJ7-HINGE-R", "BJ7-CLIP", "BJ7-SENSOR", "unknown"]
        try AIOutputParser.verifyLabelCoverage(modelLabels: modelLabels, requiredPartIDs: ["BJ7-HINGE-L", "BJ7-CLIP"])
    }

    @MainActor
    func testLabelCoverageRejectsMissingPart() {
        let modelLabels = ["BJ7-HINGE-L", "unknown"]
        XCTAssertThrowsError(
            try AIOutputParser.verifyLabelCoverage(modelLabels: modelLabels, requiredPartIDs: ["BJ7-HINGE-L", "BJ7-SENSOR"])
        )
    }

    @MainActor
    func testLabelCoverageRejectsEmptyLabels() {
        XCTAssertThrowsError(
            try AIOutputParser.verifyLabelCoverage(modelLabels: [], requiredPartIDs: ["BJ7-HINGE-L"])
        )
    }

    // MARK: - 协议能力边界（不支持的能力明确报错，绝不静默）

    @MainActor
    func testProtocolCapabilityDefaultsThrowUnsupported() async {
        // 仅检测能力的服务：分类/特征/轮廓必须明确抛错
        let service = DetectOnlyStub()
        do {
            _ = try await service.classify(crop: TestFixturesPixelBuffers.placeholder())
            XCTFail("应抛 capabilityUnsupported")
        } catch let error as AIInferenceError {
            guard case .capabilityUnsupported = error else {
                return XCTFail("应为 capabilityUnsupported，实际 \(error)")
            }
        } catch {
            XCTFail("异常类型不符：\(error)")
        }
    }
}

/// 仅声明检测能力的桩服务（协议边界测试用）。
struct DetectOnlyStub: AIInferenceService {
    let serviceID = "stub"
    let modelVersion = "stub-1.0.0"
    var capabilities: AICapabilities { [.detection] }

    func detect(in pixelBuffer: CVPixelBuffer) async throws -> AIDetectionResult {
        AIDetectionResult(instances: [], modelVersion: modelVersion, preprocessMs: 0, inferenceMs: 0, postprocessMs: 0)
    }
}

/// 测试用像素缓冲（1×1 空图像即可，协议边界测试不实际推理）。
enum TestFixturesPixelBuffers {
    static func placeholder() -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 1, 1, kCVPixelFormatType_32BGRA, nil, &buffer)
        return buffer!
    }
}
