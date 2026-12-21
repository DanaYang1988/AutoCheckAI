import CoreML
import CoreImage
import Foundation
import Vision
import AutoCheckCore

/// 图像工具：像素缓冲创建与实例裁剪（Core ML 输入预处理）。
/// 归一化（1/255、RGB）由 Core ML 模型内预处理层完成（导出规范见训练文档），
/// 此处的职责仅是尺寸与像素格式。
enum ImageUtils {
    /// Letterbox 几何（等比例填充的缩放与偏移，供像素缓冲绘制与检测框反变换共用）
    static func letterbox(imageWidth: Int, imageHeight: Int, targetWidth: Int, targetHeight: Int) -> LetterboxTransform {
        let scale = min(CGFloat(targetWidth) / CGFloat(imageWidth), CGFloat(targetHeight) / CGFloat(imageHeight))
        let drawW = CGFloat(imageWidth) * scale
        let drawH = CGFloat(imageHeight) * scale
        return LetterboxTransform(
            scale: scale,
            dx: (CGFloat(targetWidth) - drawW) / 2,
            dy: (CGFloat(targetHeight) - drawH) / 2,
            canvasWidth: CGFloat(targetWidth),
            canvasHeight: CGFloat(targetHeight)
        )
    }

    /// CGImage → CVPixelBuffer（BGRA，Core ML 模型会自动按配置转换）。
    /// **等比例填充（letterbox）**：长边贴合目标尺寸、短边灰条补齐（灰度 114，
    /// YOLO 惯例）——训练契约"App 负责 resize（等比例填充到目标尺寸）"。
    /// 直接拉伸到正方形会改变零件长宽比，导致真机检测框偏移/误检。
    /// 检测框反变换参数与绘制用同一份 letterbox 几何（见 AIAdapter.unmapBox）。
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

        // 灰底（YOLO letterbox 惯例 114）
        context.setFillColor(gray: 114.0 / 255.0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // ⚠️ CG 坐标系原点在左下：须翻转后绘制，缓冲行序才与视觉图像一致
        // （y=0 顶部）。此前未翻转——缓冲内图像上下颠倒，描边/孔/自动框选/
        // 检测框全部纵向镜像（真机"自动筛选位置不对"根因；grayPixelBuffer
        // 早有同款翻转处理，此处遗漏）。letterbox 居中对称，翻转不影响偏移几何。
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        let geometry = letterbox(
            imageWidth: cgImage.width, imageHeight: cgImage.height,
            targetWidth: width, targetHeight: height
        )
        let drawW = CGFloat(cgImage.width) * geometry.scale
        let drawH = CGFloat(cgImage.height) * geometry.scale
        context.draw(cgImage, in: CGRect(x: geometry.dx, y: geometry.dy, width: drawW, height: drawH))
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

/// Letterbox（等比例填充）几何参数：模型输入画布 ↔ 原图坐标的反变换。
/// 训练契约（Docs/ai-training-pipeline.md 第 3 节）：App 负责等比例填充到目标尺寸，
/// 模型输出框为**模型输入画布**的归一化坐标——必须反变换回原图坐标，
/// 否则检测框会在原图上整体偏移（真机框画歪的隐蔽来源）。
struct LetterboxTransform: Sendable {
    /// 缩放系数（原图边长 → 画布贴入边长）
    var scale: CGFloat
    /// 贴入位置偏移（画布像素坐标）
    var dx: CGFloat
    var dy: CGFloat
    /// 模型输入画布尺寸（像素）
    var canvasWidth: CGFloat
    var canvasHeight: CGFloat
}

/// AI 输出 → Core 检测批适配器（识别层输出进规则引擎的桥梁）。
///
/// 转换规则（与 Docs/ai-training-pipeline.md 第 3 节一致）：
/// - 类别名即 PartID（训练导出时类别表 = 规则集零件清单 + "unknown"）
/// - 低于规则引擎复核阈值（0.6）的实例由引擎分带处理，这里原样透传
/// - 未知零件（"unknown" 类/不在规则集中的类别）原样透传，由引擎的
///   wrongPart/extraPart 逻辑承担"拒识"语义——识别层不擅自丢弃
/// - 分割掩码/特征向量不进 DetectionBatch（Core 冻结），由调用方另行消费
/// - letterbox 参数非空时：模型输入画布归一化框 → 原图像素坐标 → 原图归一化框
///  （越界钳制到 [0,1]）；参数为空（演示/测试）保持原值透传
enum AIAdapter {
    static func detectionBatch(
        from result: AIDetectionResult,
        modelVersion: String,
        isDemo: Bool = false,
        letterbox: LetterboxTransform? = nil,
        imageWidth: Int = 0,
        imageHeight: Int = 0
    ) -> DetectionBatch {
        let detections = result.instances.map { instance in
            let box: BoundingBox
            if let letterbox, imageWidth > 0, imageHeight > 0 {
                box = Self.unmapBox(instance.box, letterbox: letterbox, imageWidth: imageWidth, imageHeight: imageHeight)
            } else {
                box = BoundingBox(
                    x: Double(instance.box.minX),
                    y: Double(instance.box.minY),
                    width: Double(instance.box.width),
                    height: Double(instance.box.height)
                )
            }
            return PartDetection(
                partID: PartID(instance.className),
                confidence: instance.confidence,
                box: box,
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

    /// 画布归一化框 → 原图归一化框（左上原点，越界钳制）
    static func unmapBox(_ box: CGRect, letterbox: LetterboxTransform, imageWidth: Int, imageHeight: Int) -> BoundingBox {
        let px = (box.minX * letterbox.canvasWidth - letterbox.dx) / letterbox.scale
        let py = (box.minY * letterbox.canvasHeight - letterbox.dy) / letterbox.scale
        let pw = box.width * letterbox.canvasWidth / letterbox.scale
        let ph = box.height * letterbox.canvasHeight / letterbox.scale
        let nx = min(max(px / CGFloat(imageWidth), 0), 1)
        let ny = min(max(py / CGFloat(imageHeight), 0), 1)
        let nw = min(max(pw / CGFloat(imageWidth), 0), 1 - nx)
        let nh = min(max(ph / CGFloat(imageHeight), 0), 1 - ny)
        return BoundingBox(x: Double(nx), y: Double(ny), width: Double(nw), height: Double(nh))
    }
}
