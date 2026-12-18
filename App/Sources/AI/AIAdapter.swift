import CoreML
import CoreImage
import Foundation
import Vision
import AutoCheckCore

/// 图像工具：像素缓冲创建与实例裁剪（Core ML 输入预处理）。
/// 归一化（1/255、RGB）由 Core ML 模型内预处理层完成（导出规范见训练文档），
/// 此处的职责仅是尺寸与像素格式。
enum ImageUtils {
    /// CGImage → CVPixelBuffer（BGRA，Core ML 模型会自动按配置转换）
    static func pixelBuffer(from cgImage: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attributes as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    /// 实例裁剪：归一化框（左上原点）→ 裁剪像素缓冲并缩放到分类/特征模型输入尺寸。
    static func crop(_ pixelBuffer: CVPixelBuffer, box: CGRect, outputSize: Int = AIModelCatalog.classifierInputSize) -> CVPixelBuffer? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ciImage.extent
        // CIImage 原点为左下：转换归一化框（左上原点 → 左下原点）
        let cropRect = CGRect(
            x: box.minX * extent.width,
            y: (1 - box.maxY) * extent.height,
            width: box.width * extent.width,
            height: box.height * extent.height
        ).intersection(extent)
        guard !cropRect.isEmpty else { return nil }

        let cropped = ciImage.cropped(to: cropRect)
        let context = CIContext(options: [.cacheIntermediates: false])
        var output: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, outputSize, outputSize, kCVPixelFormatType_32BGRA, nil, &output)
        guard let buffer = output else { return nil }
        context.render(cropped, to: buffer)
        return buffer
    }
}

/// AI 输出 → Core 检测批适配器（识别层输出进规则引擎的桥梁）。
///
/// 转换规则（与 Docs/ai-training-pipeline.md 第 3 节一致）：
/// - 类别名即 PartID（训练导出时类别表 = 规则集零件清单 + "unknown"）
/// - 低于规则引擎复核阈值（0.6）的实例由引擎分带处理，这里原样透传
/// - 未知零件（"unknown" 类/不在规则集中的类别）原样透传，由引擎的
///   wrongPart/extraPart 逻辑承担"拒识"语义——识别层不擅自丢弃
/// - 分割掩码/特征向量不进 DetectionBatch（Core 冻结），由调用方另行消费
enum AIAdapter {
    static func detectionBatch(
        from result: AIDetectionResult,
        modelVersion: String,
        isDemo: Bool = false
    ) -> DetectionBatch {
        let detections = result.instances.map { instance in
            PartDetection(
                partID: PartID(instance.className),
                confidence: instance.confidence,
                box: BoundingBox(
                    x: Double(instance.box.minX),
                    y: Double(instance.box.minY),
                    width: Double(instance.box.width),
                    height: Double(instance.box.height)
                ),
                candidates: instance.candidates.map {
                    DetectionCandidate(partID: PartID($0.className), confidence: $0.confidence)
                },
                occlusion: .unknown, // 检测模型未输出遮挡（引擎按"非遮挡"计数，见矩阵）
                orientation: nil,    // 方向需 orientation 分类头，未部署时引擎给"方向信息缺失→复核"
                modelVersion: modelVersion
            )
        }
        return DetectionBatch(detections: detections, modelVersion: modelVersion, isDemo: isDemo)
    }
}
