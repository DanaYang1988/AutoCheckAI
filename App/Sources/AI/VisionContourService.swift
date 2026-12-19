import Foundation
import Vision

/// 局部特征-轮廓/结构服务（Vision 实现，无需训练、真机可用）。
/// 覆盖需求 6 的"轮廓、结构"部分；"孔位"识别需 hole-detector 模型（见 AIModelCatalog），
/// 未接入时由 ModelRegistry 抛明确错误。
final class VisionContourService: AIInferenceService, @unchecked Sendable {
    let serviceID = "vision-contours"
    let modelVersion = "vision-1.0.0"
    var capabilities: AICapabilities { [.contours] }

    func contours(in pixelBuffer: CVPixelBuffer) async throws -> [AIContour] {
        try await withCheckedThrowingContinuation { continuation in
            let request = VNDetectContoursRequest()
            request.contrastAdjustment = 1.6
            request.detectsDarkOnLight = true
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
            do {
                try handler.perform([request])
                // 显式类型声明，避免 Optional.map / 数组 map 推断歧义
                let observations: [VNContoursObservation] = request.results ?? []
                let contours: [AIContour] = observations.map { observation in
                    Self.makeContour(observation: observation)
                }
                continuation.resume(returning: contours)
            } catch {
                continuation.resume(throwing: AIInferenceError.inferenceFailed("轮廓提取失败：\(error.localizedDescription)"))
            }
        }
    }

    /// 观测 → 应用轮廓（统一坐标/子路径处理，ReferenceMatchService 同款约定）：
    /// - Vision normalizedPath 为**左下原点**，App 约定**左上原点** → 翻转 Y，
    ///   否则轮廓显示上下颠倒（真机"轮廓乱码"根因之一）
    /// - 观测内多条子路径（外轮廓 + 孔洞/碎片，moveTo 分隔）取**最长子路径**，
    ///   避免把不相连的线段连成乱线进入 Hu 矩与绘制
    /// - pointCount = 实际点数（contourCount 是"轮廓条数"，不是点数）
    static func makeContour(observation: VNContoursObservation) -> AIContour {
        let subpaths = observation.normalizedPath.subpaths()
        let main = subpaths.max { $0.count < $1.count } ?? []
        let flipped = main.map { CGPoint(x: $0.x, y: 1 - $0.y) }
        return AIContour(
            normalizedPoints: flipped,
            pointCount: flipped.count,
            aspectRatio: Self.aspectRatio(of: flipped)
        )
    }
}

extension CGPath {
    /// 提取路径点（Vision 归一化坐标，左下原点）
    func points() -> [CGPoint] {
        var result: [CGPoint] = []
        applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint, .addLineToPoint:
                result.append(element.pointee.points[0])
            default:
                break
            }
        }
        return result
    }

    /// 按 moveTo 拆分子路径（外轮廓 + 孔洞/碎片分离，避免乱线相连）
    func subpaths() -> [[CGPoint]] {
        var result: [[CGPoint]] = []
        var current: [CGPoint] = []
        applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint:
                if !current.isEmpty { result.append(current) }
                current = [element.pointee.points[0]]
            case .addLineToPoint:
                current.append(element.pointee.points[0])
            default:
                break
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

extension VisionContourService {
    /// 宽高比：轮廓点包围盒 宽/高（空轮廓返回 1）。
    /// 注：部分 SDK 的 VNContoursObservation 无 aspectRatio 属性，自行计算。
    static func aspectRatio(of points: [CGPoint]) -> Double {
        guard points.count >= 2 else { return 1 }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return 1 }
        let width = maxX - minX
        let height = maxY - minY
        guard width > 0, height > 0 else { return 1 }
        return Double(width / height)
    }
}
