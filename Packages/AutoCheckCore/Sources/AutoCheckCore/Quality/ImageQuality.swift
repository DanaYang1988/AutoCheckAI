import Foundation

/// 图像质量指标（ROI 内计算）。
public struct ImageQualityMetrics: Codable, Hashable, Sendable {
    /// 拉普拉斯方差：锐度指标，越大越清晰（模糊图趋近 0）
    public var laplacianVariance: Double
    /// 平均亮度 0...255
    public var meanBrightness: Double
    /// 过曝/欠曝截断像素占比 [0,1]
    public var clippedPixelRatio: Double

    public init(laplacianVariance: Double, meanBrightness: Double, clippedPixelRatio: Double) {
        self.laplacianVariance = laplacianVariance
        self.meanBrightness = meanBrightness
        self.clippedPixelRatio = clippedPixelRatio
    }
}

/// 质量失败原因。
public enum QualityMetricKind: String, Codable, Hashable, Sendable {
    case blur
    case tooDark
    case tooBright
}

public enum ImageQualityVerdict: String, Codable, Hashable, Sendable {
    case pass
    case fail
}

/// 质量门判定结果。
public struct QualityDecision: Codable, Hashable, Sendable {
    public var verdict: ImageQualityVerdict
    public var failedMetrics: [QualityMetricKind]
    public var metrics: ImageQualityMetrics

    public init(verdict: ImageQualityVerdict, failedMetrics: [QualityMetricKind], metrics: ImageQualityMetrics) {
        self.verdict = verdict
        self.failedMetrics = failedMetrics
        self.metrics = metrics
    }
}

/// 质量门阈值（初始值待真机标定，见 Docs/device-verification-checklist.md）。
public struct QualityGateConfig: Codable, Hashable, Sendable {
    public var minLaplacianVariance: Double
    public var minMeanBrightness: Double
    public var maxMeanBrightness: Double
    public var maxClippedRatio: Double

    public init(
        minLaplacianVariance: Double = 60,
        minMeanBrightness: Double = 45,
        maxMeanBrightness: Double = 210,
        maxClippedRatio: Double = 0.02
    ) {
        self.minLaplacianVariance = minLaplacianVariance
        self.minMeanBrightness = minMeanBrightness
        self.maxMeanBrightness = maxMeanBrightness
        self.maxClippedRatio = maxClippedRatio
    }

    public static let standard = QualityGateConfig()
}

/// 质量门纯判定：指标 + 阈值 → 通过/失败。
/// 计算在 App 层（vImage 加速实现），判定在此处（Windows 可测）。
public enum QualityGate {
    public static func decide(_ metrics: ImageQualityMetrics, config: QualityGateConfig = .standard) -> QualityDecision {
        var failed: [QualityMetricKind] = []
        if metrics.laplacianVariance < config.minLaplacianVariance {
            failed.append(.blur)
        }
        if metrics.meanBrightness < config.minMeanBrightness {
            failed.append(.tooDark)
        }
        if metrics.meanBrightness > config.maxMeanBrightness {
            failed.append(.tooBright)
        }
        if metrics.clippedPixelRatio > config.maxClippedRatio {
            // 截断像素偏多：按整体亮度归因到过曝或欠曝
            if metrics.meanBrightness >= 128 {
                failed.append(.tooBright)
            } else {
                failed.append(.tooDark)
            }
        }
        return QualityDecision(verdict: failed.isEmpty ? .pass : .fail, failedMetrics: failed, metrics: metrics)
    }
}

/// 质量指标计算服务协议。App 层用 vImage 实现；
/// Core 内置 NaiveImageMetrics 参考实现，用于验证算法数学正确性。
public protocol ImageMetricProvider: Sendable {
    func computeMetrics(pixels: any PixelAccess, in roi: BoundingBox?) -> ImageQualityMetrics
}
