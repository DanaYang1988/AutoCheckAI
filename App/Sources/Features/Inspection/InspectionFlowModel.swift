import Foundation
import Observation
import SwiftData
import UIKit
import CoreML
import AutoCheckCore

/// 检测流程状态机（一次检测会话的数据载体）。
/// 导航路径（WorkbenchRoute）只描述步骤，流程数据全部在此模型内。
/// 显式 @MainActor：持有 UIImage 且仅被 UI 层使用。
@Observable
@MainActor
final class InspectionFlowModel {
    /// 选中的车型代号
    var vehicleCode: String?
    /// 扫码预置的零件号（协议第 6 条：检测成像图保存到该零件固定文件夹）
    var presetPartIDRaw: String?
    /// 该车型当前激活的规则集（从 SwiftData 加载）
    var ruleSet: AssemblyRuleSet?
    /// 拍摄原图（已做 EXIF 方向归一化，后续所有坐标以视觉正立图像为准）
    var capturedImage: UIImage?
    /// 质量门判定结果
    var qualityDecision: QualityDecision?
    /// 规则引擎判定结果
    var result: InspectionResult?
    /// 本次检测记录 ID（落库后生成）
    var inspectionID: UUID?
    /// 异步推理中
    var isProcessing = false
    /// 用户可见错误 key（xcstrings）
    var errorMessageKey: String?
    /// 错误详情（补充技术信息，如模型输出异常的具体字段）
    var errorDetail: String?

    /// 开始新一轮检测
    func reset() {
        capturedImage = nil
        qualityDecision = nil
        result = nil
        inspectionID = nil
        errorMessageKey = nil
    }

    /// 拍摄质量门 ROI：规则集所有 zone 的并集外扩 10%（无 zone 时 nil = 全图）
    func guideROI() -> BoundingBox? {
        guard let ruleSet else { return nil }
        let zones = ruleSet.expectations.compactMap(\.zone)
        guard !zones.isEmpty else { return nil }
        let minX = zones.map(\.x).min()!
        let minY = zones.map(\.y).min()!
        let maxX = zones.map { $0.x + $0.width }.max()!
        let maxY = zones.map { $0.y + $0.height }.max()!
        let expandX = (maxX - minX) * 0.05
        let expandY = (maxY - minY) * 0.05
        return BoundingBox(
            x: minX - expandX,
            y: minY - expandY,
            width: maxX - minX + 2 * expandX,
            height: maxY - minY + 2 * expandY
        )
    }

    /// 拍摄质量检测：分辨率门 → 灰度像素 + ROI → vImage 指标 → 质量门判定（判定纯逻辑在 Core）。
    func runQualityGate() {
        guard let image = capturedImage, let gray = image.grayPixelBuffer() else {
            errorMessageKey = "error.imageProcessing"
            return
        }
        // 分辨率门（第一道防线，App 层策略）：过低分辨率无法支撑零件识别，直接拒绝并提示
        guard CameraService.resolutionIsSufficient(pixels: gray) else {
            errorMessageKey = "error.lowResolution"
            return
        }
        let metrics = VImageQualityMetrics().computeMetrics(pixels: gray, in: guideROI())
        qualityDecision = QualityGate.decide(metrics)
    }

    /// 某车型当前激活的规则集（车型选择页与扫码页共用）
    static func activeRuleSet(for code: String, context: ModelContext) -> AssemblyRuleSet? {
        let descriptor = FetchDescriptor<RuleSetEntity>(
            predicate: #Predicate { $0.vehicleModelCode == code && $0.isActive }
        )
        guard let entity = try? context.fetch(descriptor).first,
              let ruleSet = try? JSONDecoder().decode(AssemblyRuleSet.self, from: entity.payloadJSON) else {
            return nil
        }
        return ruleSet
    }

    // MARK: - 真实模型推理（阶段二）

    /// 真实识别链路：检测 →（可选）细分类 → 适配 → DetectionBatch（交规则引擎）。
    /// 模型缺失/加载失败/输出异常均抛 AIInferenceError，由调用方映射为双语文案。
    private func runRealInference(image: UIImage, ruleSet: AssemblyRuleSet, context: ModelContext) async throws -> DetectionBatch {
        let fetched = try context.fetch(FetchDescriptor<MLModelInfoEntity>())
        // @Model 实体非 Sendable：映射为登记快照（Sendable）后再进入异步链路
        let entities = fetched.map {
            AIModelRegistration(name: $0.name, version: $0.version, installedAt: $0.installedAt)
        }
        let registry = ModelRegistry.shared

        // 预处理（像素缓冲创建）单独计时，填入结果供自检/性能监控
        let preStart = CFAbsoluteTimeGetCurrent()
        guard let cgImage = image.cgImage,
              let pixels = ImageUtils.pixelBuffer(
                from: cgImage,
                width: AIModelCatalog.detectorInputSize,
                height: AIModelCatalog.detectorInputSize
              ) else {
            throw AIInferenceError.inferenceFailed("图像转像素缓冲失败")
        }
        let preprocessMs = (CFAbsoluteTimeGetCurrent() - preStart) * 1000

        // 类别表 = 规则集零件清单（与规则引擎 PartID 一致）+ unknown 拒识类；
        // 模型自带标签文件时以它为准并校验覆盖（见 CoreMLDetector.init）
        var classNames = ruleSet.expectations.map { $0.partID.rawValue }
        classNames.append("unknown")
        let detectorBundle = try registry.load(named: AIModelCatalog.detectorName, entities: entities)
        let detector = try CoreMLDetector(bundle: detectorBundle, classNames: classNames)
        var result = try await detector.detect(in: pixels)
        result = AIDetectionResult(
            instances: result.instances,
            modelVersion: result.modelVersion,
            preprocessMs: preprocessMs,
            inferenceMs: result.inferenceMs,
            postprocessMs: result.postprocessMs
        )

        // 细分类（能力可选）：逐实例裁剪分类，更新型号候选（top-K）
        if let classifierBundle = try? registry.load(named: AIModelCatalog.classifierName, entities: entities) {
            let classifier = try CoreMLClassifier(bundle: classifierBundle, classNames: classNames)
            var instances = result.instances
            for index in instances.indices {
                guard let crop = ImageUtils.crop(pixels, box: instances[index].box) else { continue }
                if let refined = try? await classifier.classify(crop: crop) {
                    instances[index].candidates = refined
                }
            }
            result = AIDetectionResult(
                instances: instances,
                modelVersion: result.modelVersion,
                preprocessMs: result.preprocessMs,
                inferenceMs: result.inferenceMs,
                postprocessMs: result.postprocessMs
            )
        }

        // 检测框反变换：模型输出为 640×640 画布（letterbox 等比例填充）归一化坐标，
        // 须映射回原图坐标（否则框整体偏移）——几何与像素缓冲创建同一份参数
        let geometry = ImageUtils.letterbox(
            imageWidth: cgImage.width, imageHeight: cgImage.height,
            targetWidth: AIModelCatalog.detectorInputSize, targetHeight: AIModelCatalog.detectorInputSize
        )
        return AIAdapter.detectionBatch(
            from: result,
            modelVersion: detectorBundle.version,
            isDemo: false,
            letterbox: geometry,
            imageWidth: cgImage.width,
            imageHeight: cgImage.height
        )
    }

    /// AIInferenceError → 双语文案 key
    private static func messageKey(for error: AIInferenceError) -> String {
        switch error {
        case .modelNotInstalled:
            "error.modelNotConfigured"
        case .modelLoadFailed:
            "error.modelLoadFailed"
        case .capabilityUnsupported, .inferenceFailed, .invalidOutput:
            "error.detectionFailed"
        }
    }

    /// 技术细节（附在文案下方，帮助定位契约/文件问题）
    private static func detailText(for error: AIInferenceError) -> String {
        switch error {
        case .modelNotInstalled(let name):
            "model: \(name)"
        case .modelLoadFailed(let name, let reason):
            "model: \(name) — \(reason)"
        case .capabilityUnsupported(let message), .inferenceFailed(let message), .invalidOutput(let message):
            message
        }
    }

    /// 完整检测：识别（演示器/真实模型）→ 规则判定 → 落库（图片存盘 + 记录 JSON 快照）。
    /// 演示模式以外的"真实模型"尚未接入：诚实报错，绝不伪造检测结果。
    func runInspection(appState: AppState, context: ModelContext) async {
        guard let ruleSet, let image = capturedImage else {
            errorMessageKey = "error.missingInput"
            return
        }
        isProcessing = true
        defer { isProcessing = false }

        let batch: DetectionBatch
        if appState.isDemoMode {
            let service = ScriptedDemoDetectionService(ruleSet: ruleSet, scenario: appState.scenario)
            guard let gray = image.grayPixelBuffer() else {
                errorMessageKey = "error.imageProcessing"
                return
            }
            do {
                batch = try await service.detect(image: ImageInput(pixels: gray))
            } catch {
                errorMessageKey = "error.detectionFailed"
                return
            }
        } else {
            // 真实模型分支（阶段二）：检测 → 细分类 → 适配 → 规则引擎。
            // 模型未接入/加载失败/契约不匹配时抛明确错误提示（含技术细节），
            // 绝不回退为模拟数据冒充真实识别。
            do {
                batch = try await runRealInference(image: image, ruleSet: ruleSet, context: context)
            } catch let error as AIInferenceError {
                errorMessageKey = Self.messageKey(for: error)
                errorDetail = Self.detailText(for: error)
                return
            } catch {
                errorMessageKey = "error.detectionFailed"
                return
            }
        }

        var evaluation = DefaultRuleEngine().evaluate(batch: batch, ruleSet: ruleSet, config: .standard)

        // 质量门失败却"仍要检测"：附加 imageQualityPoor 问题（warning→复核），
        // 并确保裁决不低于 review——低质量图的检测结果绝不自动放行（判定矩阵第 14 行）
        if let quality = qualityDecision, quality.verdict == .fail {
            var issues = evaluation.issues
            issues.append(InspectionIssue(kind: .imageQualityPoor, partID: PartID("QUALITY"), severity: .warning))
            let verdict: InspectionVerdict = evaluation.verdict == .ok ? .review : evaluation.verdict
            evaluation = InspectionResult(
                inspectionID: evaluation.inspectionID,
                verdict: verdict,
                issues: issues,
                counts: evaluation.counts,
                detections: evaluation.detections,
                vehicleModelCode: evaluation.vehicleModelCode,
                ruleSetVersion: evaluation.ruleSetVersion,
                modelVersion: evaluation.modelVersion,
                isDemo: evaluation.isDemo,
                inspectedAt: evaluation.inspectedAt
            )
        }

        // 落库：原图/缩略图存盘（相对路径），信封 JSON 快照入库
        do {
            let id = UUID()
            guard let jpegData = image.jpegData(compressionQuality: 0.8) else {
                errorMessageKey = "error.imageProcessing"
                return
            }
            let relativePath = try ImageStore.shared.saveInspectionImage(jpegData, id: id)
            var thumbnailPath: String? = nil
            if let thumbData = image.thumbnailJPEGData(maxDimension: 400) {
                thumbnailPath = try ImageStore.shared.saveThumbnail(thumbData, id: id)
            }

            let envelope = InspectionRecordEnvelope(imageQuality: qualityDecision, result: evaluation)
            let envelopeData = try InspectionRecordEnvelope.encode(envelope)
            let record = InspectionRecordEntity(
                inspectionID: id,
                vehicleModelCode: ruleSet.vehicleModelCode,
                verdictRaw: evaluation.verdict.rawValue,
                ruleSetVersion: ruleSet.version,
                modelVersion: batch.modelVersion,
                isDemo: batch.isDemo,
                imageRelativePath: relativePath,
                thumbnailRelativePath: thumbnailPath,
                resultJSON: envelopeData
            )
            context.insert(record)
            try context.save()

            // 协议第 6 条：扫码检测时，成像图额外保存到按零件命名的固定文件夹
            if let presetPartIDRaw {
                let sourceURL = ImageStore.shared.url(forRelativePath: relativePath)
                do {
                    try DetectionImageFolder.saveCopy(partID: presetPartIDRaw, imageID: id.uuidString, sourceURL: sourceURL)
                } catch {
                    // 固定文件夹复制失败不影响检测主链路（记录已保存），仅记日志
                    print("[AutoCheckAI] 零件文件夹保存失败：\(error)")
                }
            }

            result = evaluation
            inspectionID = id
        } catch {
            errorMessageKey = "error.saveFailed"
        }
    }
}
