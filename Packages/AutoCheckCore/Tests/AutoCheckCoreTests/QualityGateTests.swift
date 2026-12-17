import Testing
@testable import AutoCheckCore

struct QualityGateTests {
    private func metrics(
        variance: Double = 200,
        brightness: Double = 120,
        clipped: Double = 0.0
    ) -> ImageQualityMetrics {
        ImageQualityMetrics(laplacianVariance: variance, meanBrightness: brightness, clippedPixelRatio: clipped)
    }

    @Test func allGoodPasses() {
        let decision = QualityGate.decide(metrics())
        #expect(decision.verdict == ImageQualityVerdict.pass)
        #expect(decision.failedMetrics.isEmpty)
    }

    @Test func blurFails() {
        let decision = QualityGate.decide(metrics(variance: 10))
        #expect(decision.verdict == ImageQualityVerdict.fail)
        #expect(decision.failedMetrics == [QualityMetricKind.blur])
    }

    @Test func tooDarkFails() {
        let decision = QualityGate.decide(metrics(brightness: 20))
        #expect(decision.failedMetrics == [QualityMetricKind.tooDark])
    }

    @Test func tooBrightFails() {
        let decision = QualityGate.decide(metrics(brightness: 240))
        #expect(decision.failedMetrics == [QualityMetricKind.tooBright])
    }

    @Test func clippedPixelsBrightSideCountsAsTooBright() {
        let decision = QualityGate.decide(metrics(brightness: 200, clipped: 0.5))
        #expect(decision.failedMetrics.contains(QualityMetricKind.tooBright))
    }

    @Test func clippedPixelsDarkSideCountsAsTooDark() {
        let decision = QualityGate.decide(metrics(brightness: 30, clipped: 0.5))
        #expect(decision.failedMetrics.contains(QualityMetricKind.tooDark))
    }

    @Test func multipleFailuresAreAllReported() {
        let decision = QualityGate.decide(metrics(variance: 5, brightness: 10, clipped: 0.9))
        #expect(decision.verdict == ImageQualityVerdict.fail)
        #expect(decision.failedMetrics.contains(QualityMetricKind.blur))
        #expect(decision.failedMetrics.contains(QualityMetricKind.tooDark))
    }

    @Test func exactThresholdBoundaryPasses() {
        // 恰等于最小方差阈值 60 → 通过（< 才失败）
        let decision = QualityGate.decide(metrics(variance: 60))
        #expect(!decision.failedMetrics.contains(QualityMetricKind.blur))
    }
}
