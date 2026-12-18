import Foundation
import Observation
import SwiftData
import UIKit
import AutoCheckCore

/// 检测流程状态机（一次检测会话的数据载体）。
/// 导航路径（WorkbenchRoute）只描述步骤，流程数据全部在此模型内。
/// 显式 @MainActor：持有 UIImage 且仅被 UI 层使用。
@Observable
@MainActor
final class InspectionFlowModel {
    /// 选中的车型代号
    var vehicleCode: String?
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
            // 真实 Core ML 模型接入点（阶段二）：此处换成 CoreMLDetectionService。
            // 未接入前绝不假装检测成功。
            errorMessageKey = "error.modelNotConfigured"
            return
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

            result = evaluation
            inspectionID = id
        } catch {
            errorMessageKey = "error.saveFailed"
        }
    }
}
