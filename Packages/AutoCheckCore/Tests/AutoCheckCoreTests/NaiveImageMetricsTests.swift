import Testing
@testable import AutoCheckCore

/// NaiveImageMetrics 参考实现的数学正确性：
/// 合成图像（纯色/棋盘/噪声）的指标应落在预期范围，供 vImage 实现对照。
struct NaiveImageMetricsTests {
    private let metrics = NaiveImageMetrics()

    @Test func flatImageHasZeroVariance() {
        let image = GrayImageBuffer(width: 16, height: 16, fill: 128)
        let m = metrics.computeMetrics(pixels: image, in: nil)
        #expect(m.laplacianVariance == 0)
        #expect(m.meanBrightness == 128)
        #expect(m.clippedPixelRatio == 0)
    }

    @Test func checkerboardHasLargeVariance() {
        var data = [UInt8](repeating: 0, count: 16 * 16)
        for y in 0..<16 {
            for x in 0..<16 {
                data[y * 16 + x] = (x + y) % 2 == 0 ? 0 : 255
            }
        }
        let image = GrayImageBuffer(width: 16, height: 16, data: data)
        let m = metrics.computeMetrics(pixels: image, in: nil)
        #expect(m.laplacianVariance > 10_000)
    }

    @Test func solidWhiteIsFullyClipped() {
        let image = GrayImageBuffer(width: 8, height: 8, fill: 255)
        let m = metrics.computeMetrics(pixels: image, in: nil)
        #expect(m.clippedPixelRatio == 1)
        #expect(m.meanBrightness == 255)
    }

    @Test func solidBlackIsFullyClipped() {
        let image = GrayImageBuffer(width: 8, height: 8, fill: 0)
        let m = metrics.computeMetrics(pixels: image, in: nil)
        #expect(m.clippedPixelRatio == 1)
        #expect(m.meanBrightness == 0)
    }

    @Test func roiLimitsComputation() {
        // 左半纯色（模糊）、右半棋盘（清晰）
        var data = [UInt8](repeating: 0, count: 16 * 16)
        for y in 0..<16 {
            for x in 0..<16 {
                data[y * 16 + x] = x >= 8 ? ((x + y) % 2 == 0 ? 0 : 255) : 128
            }
        }
        let image = GrayImageBuffer(width: 16, height: 16, data: data)
        let flatROI = BoundingBox(x: 0, y: 0, width: 0.5, height: 1)
        let checkerROI = BoundingBox(x: 0.5, y: 0, width: 0.5, height: 1)
        #expect(metrics.computeMetrics(pixels: image, in: flatROI).laplacianVariance == 0)
        #expect(metrics.computeMetrics(pixels: image, in: checkerROI).laplacianVariance > 10_000)
    }

    @Test func blurImageFailsQualityGate() {
        let image = GrayImageBuffer(width: 16, height: 16, fill: 128)
        let m = metrics.computeMetrics(pixels: image, in: nil)
        let decision = QualityGate.decide(m)
        #expect(decision.verdict == ImageQualityVerdict.fail)
        #expect(decision.failedMetrics.contains(.blur))
    }

    @Test func tinyROIYieldsZeroVariance() {
        // 1x1 ROI 无法计算拉普拉斯 → 方差 0，不崩溃
        let image = GrayImageBuffer(width: 16, height: 16, fill: 128)
        let tinyROI = BoundingBox(x: 0.5, y: 0.5, width: 0.01, height: 0.01)
        let m = metrics.computeMetrics(pixels: image, in: tinyROI)
        #expect(m.laplacianVariance == 0)
    }
}
