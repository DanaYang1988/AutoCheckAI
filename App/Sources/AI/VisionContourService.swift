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
                    let points = observation.normalizedPath.points()
                    return AIContour(
                        normalizedPoints: points,
                        pointCount: observation.contourCount,
                        aspectRatio: Self.aspectRatio(of: points)
                    )
                }
                continuation.resume(returning: contours)
            } catch {
                continuation.resume(throwing: AIInferenceError.inferenceFailed("轮廓提取失败：\(error.localizedDescription)"))
            }
        }
    }
}

extension CGPath {
    /// 提取路径点（归一化坐标）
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
