import Testing
@testable import AutoCheckCore

struct QuantityCounterTests {
    private let part = TestFixtures.hingeL
    private let config = RuleEngineConfig.standard

    @Test func allTrusted() {
        let detections = [
            TestFixtures.detection(part, confidence: 0.90, box: .init(x: 0.1, y: 0.1, width: 0.1, height: 0.1)),
            TestFixtures.detection(part, confidence: 0.99, box: .init(x: 0.3, y: 0.1, width: 0.1, height: 0.1))
        ]
        let c = QuantityCounter.counts(for: part, in: detections, config: config)
        #expect(c.trusted == 2 && c.suspicious == 0 && c.unreliable == 0 && c.occluded == 0)
    }

    @Test func suspiciousBand() {
        let detections = [
            TestFixtures.detection(part, confidence: 0.70, box: .init(x: 0.1, y: 0.1, width: 0.1, height: 0.1)),
            TestFixtures.detection(part, confidence: 0.60, box: .init(x: 0.3, y: 0.1, width: 0.1, height: 0.1))
        ]
        let c = QuantityCounter.counts(for: part, in: detections, config: config)
        #expect(c.trusted == 0 && c.suspicious == 2)
    }

    @Test func thresholdsAreExactBoundaries() {
        // 0.85 整为可信，0.60 整为可疑
        let d1 = TestFixtures.detection(part, confidence: 0.85, box: .init(x: 0.1, y: 0.1, width: 0.1, height: 0.1))
        let d2 = TestFixtures.detection(part, confidence: 0.60, box: .init(x: 0.3, y: 0.1, width: 0.1, height: 0.1))
        let c = QuantityCounter.counts(for: part, in: [d1, d2], config: config)
        #expect(c.trusted == 1 && c.suspicious == 1)
    }

    @Test func unreliableBand() {
        let detections = [
            TestFixtures.detection(part, confidence: 0.59, box: .init(x: 0.1, y: 0.1, width: 0.1, height: 0.1))
        ]
        let c = QuantityCounter.counts(for: part, in: detections, config: config)
        #expect(c.unreliable == 1 && c.trusted == 0 && c.suspicious == 0)
    }

    @Test func occludedSeparated() {
        let detections = [
            TestFixtures.detection(part, confidence: 0.95, box: .init(x: 0.1, y: 0.1, width: 0.1, height: 0.1), occlusion: .occluded),
            TestFixtures.detection(part, confidence: 0.95, box: .init(x: 0.3, y: 0.1, width: 0.1, height: 0.1), occlusion: .partial)
        ]
        let c = QuantityCounter.counts(for: part, in: detections, config: config)
        #expect(c.occluded == 1 && c.trusted == 1)
    }

    @Test func ignoresOtherParts() {
        let detections = [
            TestFixtures.detection(TestFixtures.clip, box: .init(x: 0.1, y: 0.1, width: 0.1, height: 0.1))
        ]
        let c = QuantityCounter.counts(for: part, in: detections, config: config)
        #expect(c.trusted == 0 && c.suspicious == 0 && c.unreliable == 0 && c.occluded == 0)
    }
}
