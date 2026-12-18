import Foundation

/// 图像质量指标的朴素参考实现（双层循环，不依赖平台加速框架）。
/// 用途：
/// 1. 在 Windows/CI 上验证拉普拉斯方差、亮度、截断比的计算数学正确；
/// 2. App 层 vImage 加速实现以它为黄金值对照（同一批合成图像）。
public struct NaiveImageMetrics: ImageMetricProvider {
    // 隐式成员初始化器是 internal 的，非 @testable 引用方（AppTests）无法构造，须显式声明
    public init() {}

    public func computeMetrics(pixels: any PixelAccess, in roi: BoundingBox?) -> ImageQualityMetrics {
        // ROI（归一化）→ 像素矩形
        var x0 = 0, y0 = 0
        var x1 = pixels.width, y1 = pixels.height
        if let roi = roi {
            x0 = min(pixels.width, max(0, Int(roi.x * Double(pixels.width))))
            y0 = min(pixels.height, max(0, Int(roi.y * Double(pixels.height))))
            x1 = min(pixels.width, max(0, Int((roi.x + roi.width) * Double(pixels.width))))
            y1 = min(pixels.height, max(0, Int((roi.y + roi.height) * Double(pixels.height))))
        }
        guard x1 > x0, y1 > y0 else {
            return ImageQualityMetrics(laplacianVariance: 0, meanBrightness: 0, clippedPixelRatio: 1)
        }

        // 拉普拉斯（3x3 核）只在内部像素计算，避免边界伪值
        var lapSum = 0.0
        var lapSumSquares = 0.0
        var lapCount = 0.0
        if x1 - x0 >= 3, y1 - y0 >= 3 {
            for y in (y0 + 1)..<(y1 - 1) {
                for x in (x0 + 1)..<(x1 - 1) {
                    let v = 4 * Double(pixels.luminance(x: x, y: y))
                        - Double(pixels.luminance(x: x - 1, y: y))
                        - Double(pixels.luminance(x: x + 1, y: y))
                        - Double(pixels.luminance(x: x, y: y - 1))
                        - Double(pixels.luminance(x: x, y: y + 1))
                    lapSum += v
                    lapSumSquares += v * v
                    lapCount += 1
                }
            }
        }
        let lapMean = lapCount > 0 ? lapSum / lapCount : 0
        let lapVariance = lapCount > 0 ? max(0, lapSumSquares / lapCount - lapMean * lapMean) : 0

        // 亮度均值 + 截断像素占比（0/255）
        var brightSum = 0.0
        var clipped = 0
        var total = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let v = pixels.luminance(x: x, y: y)
                brightSum += Double(v)
                if v == 0 || v == 255 {
                    clipped += 1
                }
                total += 1
            }
        }

        return ImageQualityMetrics(
            laplacianVariance: lapVariance,
            meanBrightness: brightSum / Double(total),
            clippedPixelRatio: Double(clipped) / Double(total)
        )
    }
}
