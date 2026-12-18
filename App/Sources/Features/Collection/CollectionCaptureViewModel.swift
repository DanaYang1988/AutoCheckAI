import Foundation
import Observation
import SwiftData
import UIKit
import AutoCheckCore

/// 连拍界面状态与拍摄处理。
/// 质量检查复用冻结的质量门（全图判定——采集无 ROI 概念），门槛不降低。
@Observable
@MainActor
final class CollectionCaptureViewModel {
    let batchID: String
    let vehicleModelCode: String

    var selectedPartIDRaw: String?
    var sampleIDText = ""
    var viewAngle: CaptureViewAngle = .front
    var lighting: CaptureLightingCondition = .indoorLED
    /// 相册导入来源时：用户是否明确确认为真实现场照片（来源记录始终保留为 imported）
    var sourceConfirmed = false
    /// 最近一次拍摄结果（质量状态 + 清晰度分数）
    var lastQualityRaw: String?
    var lastSharpnessScore: Double?
    var lastWasDuplicate = false
    var errorMessageKey: String?

    init(batchID: String, vehicleModelCode: String) {
        self.batchID = batchID
        self.vehicleModelCode = vehicleModelCode
    }

    /// 处理一次拍摄：方向归一化 → 分辨率门 → vImage 质量门 → 保存管线（校验/落盘/哈希/去重）。
    func processCapture(imageData: Data, image: UIImage, source: CaptureSource, context: ModelContext) {
        do {
            let normalized = image.normalizedOrientation()
            guard let gray = normalized.grayPixelBuffer() else {
                errorMessageKey = "error.imageProcessing"
                return
            }
            guard CameraService.resolutionIsSufficient(pixels: gray) else {
                errorMessageKey = "error.lowResolution"
                return
            }
            // 全图质量（采集场景无 ROI；质量门与阈值均为冻结件，不降低）
            let metrics = VImageQualityMetrics().computeMetrics(pixels: gray, in: nil)
            let decision = QualityGate.decide(metrics)
            let qualityRaw = CollectionQualityMapper.qualityRaw(
                decision: decision,
                resolutionOK: true
            )

            let entity = try CollectionCaptureSaver.save(
                CollectionCaptureSaver.Input(
                    imageData: imageData,
                    partIDRaw: selectedPartIDRaw ?? "",
                    physicalSampleID: sampleIDText,
                    vehicleModelCode: vehicleModelCode,
                    batchID: batchID,
                    viewAngle: viewAngle,
                    lighting: lighting,
                    capturedAt: Date(),
                    qualityRaw: qualityRaw,
                    sharpnessScore: metrics.laplacianVariance,
                    sourceRaw: source.rawValue,
                    sourceConfirmed: sourceConfirmed
                ),
                context: context
            )

            lastQualityRaw = qualityRaw
            lastSharpnessScore = metrics.laplacianVariance
            lastWasDuplicate = entity.isDuplicate
            errorMessageKey = nil

            // 新样本编号自动登记（已存在则跳过）
            registerSampleIfNeeded(context: context)
        } catch {
            errorMessageKey = "error.saveFailed"
        }
    }

    /// 实物样本自动登记（唯一性守卫保证不重复）
    private func registerSampleIfNeeded(context: ModelContext) {
        guard let partIDRaw = selectedPartIDRaw else { return }
        let trimmed = sampleIDText.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        do {
            try CollectionUniqueGuard.ensureSampleIDAvailable(trimmed, context: context)
            context.insert(PhysicalSampleEntity(
                sampleID: trimmed,
                partIDRaw: partIDRaw,
                vehicleModelCode: vehicleModelCode
            ))
            try context.save()
        } catch {
            // 已存在或格式非法：静默（拍摄主链路已校验过格式）
        }
    }
}
