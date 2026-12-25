import XCTest
@testable import AutoCheckAI

/// 多张样张融合计算测试（用户要求"融合计算"替代逐张取最佳）：
/// 加权平均（权重=相似度²）+ 模板孔并集 + 判定阈值取最大。
final class SampleFusionTests: XCTestCase {

    private func outcome(score: Double, similarity: Double) -> ReferenceMatchOutcome {
        ReferenceMatchOutcome(
            score: score,
            similarity: similarity,
            contourSimilarity: similarity,
            imageSimilarity: similarity,
            thresholdScore: 400,
            verdict: .ok,
            diffRegions: [],
            holeComparison: HoleDetector.HoleComparison(templateCount: 0, detectionCount: 0, issues: [])
        )
    }

    func testFuseWeightedAverage() {
        // A 相似 0.6（权重 0.36），B 相似 0.8（权重 0.64）
        let a = outcome(score: 400, similarity: 0.6)
        let b = outcome(score: 200, similarity: 0.8)
        let (fused, worstIndex) = ReferenceMatchService.fuse(results: [(a, 400), (b, 400)])
        // 融合分 = (400×0.36 + 200×0.64) / 1.0 = 272
        XCTAssertEqual(fused.score, 272.0, accuracy: 0.5, "加权平均差异分")
        let expectedSimilarity: Double = 1.0 - 272.0 / 1000.0
        XCTAssertEqual(fused.similarity, expectedSimilarity, accuracy: 0.001)
        XCTAssertEqual(fused.thresholdScore, 400)
        // 272 ≥ 0.6×400=240 → 复核
        XCTAssertEqual(fused.verdict, .review)
        // 最可疑样张：A 权重×分=144 > B 128 → 索引 0
        XCTAssertEqual(worstIndex, 0)
    }

    func testFuseSingleSampleIdentity() {
        let a = outcome(score: 300, similarity: 0.7)
        let (fused, _) = ReferenceMatchService.fuse(results: [(a, 400)])
        XCTAssertEqual(fused.score, 300.0, accuracy: 1e-9, "单样张融合 = 原样")
        XCTAssertEqual(fused.similarity, 0.7, accuracy: 1e-9)
    }

    func testFuseDefectRaisesAllScores() {
        // 真实缺陷：所有样张分数都高 → 融合分仍高 → NG（单样张择优会被
        // 某张偶然低分掩盖，融合不会）
        let a = outcome(score: 600, similarity: 0.4)
        let b = outcome(score: 550, similarity: 0.45)
        let (fused, _) = ReferenceMatchService.fuse(results: [(a, 400), (b, 400)])
        XCTAssertGreaterThanOrEqual(fused.score, 550, "缺陷让所有样张分数高，融合分仍高")
        XCTAssertEqual(fused.verdict, .ng)
    }

    func testFuseMismatchedSampleDiluted() {
        // 一张角度不匹配（分数高但相似度低→权重低）不主导融合结果
        let good1 = outcome(score: 150, similarity: 0.85)
        let good2 = outcome(score: 180, similarity: 0.82)
        let bad = outcome(score: 500, similarity: 0.5)
        let (fused, _) = ReferenceMatchService.fuse(results: [(good1, 400), (good2, 400), (bad, 400)])
        // 权重：0.7225 / 0.6724 / 0.25；bad 权重仅 15%
        let w1: Double = 0.7225
        let w2: Double = 0.6724
        let w3: Double = 0.25
        let expected: Double = (150.0 * w1 + 180.0 * w2 + 500.0 * w3) / (w1 + w2 + w3)
        XCTAssertEqual(fused.score, expected, accuracy: 1.0)
        XCTAssertEqual(fused.verdict, .ok, "低相似样张被稀释，不误报")
    }

    func testFuseThresholdTakesMax() {
        let a = outcome(score: 300, similarity: 0.7)
        let b = outcome(score: 300, similarity: 0.7)
        let (fused, _) = ReferenceMatchService.fuse(results: [(a, 400), (b, 500)])
        XCTAssertEqual(fused.thresholdScore, 500, "阈值取各样张最大值（保守）")
        XCTAssertEqual(fused.verdict, .review, "300 ≥ 0.6×500=300 → 复核")
    }

    func testMergeTemplateHoleSets() {
        let hole = { (x: Double, y: Double, area: Double) in
            HoleDetector.DetectedHole(center: CGPoint(x: x, y: y), relativeArea: area)
        }
        let setA = [hole(0.3, 0.3, 0.02), hole(0.6, 0.6, 0.01)]
        let setB = [hole(0.32, 0.31, 0.01), hole(0.8, 0.8, 0.015)]
        let merged = HoleDetector.merge(templateSets: [setA, setB])
        XCTAssertEqual(merged.count, 3, "位置重叠的去重，新位置保留")
        let at03 = merged.first { hypot($0.center.x - 0.3, $0.center.y - 0.3) < 0.05 }
        XCTAssertEqual(at03?.relativeArea, 0.02, "重叠孔保留面积大者")
        XCTAssertNotNil(merged.first { hypot($0.center.x - 0.8, $0.center.y - 0.8) < 0.05 },
                        "某张漏检的孔由其他样张补上")
    }
}
