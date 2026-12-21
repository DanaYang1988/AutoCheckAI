import XCTest
import UIKit
@testable import AutoCheckAI

/// 图像差异比对引擎测试（综合判定 + 差异区域标注 + 规则）：
/// 合成图在 CI 上做确定性断言——错漏装的核心判定逻辑不依赖真机。
final class ImageDiffTests: XCTestCase {

    /// 合成 640×640：白底 + 居中深灰矩形（模拟零件主体）
    private func syntheticImage(withDefect: Bool) -> UIImage {
        let size = CGSize(width: 640, height: 640)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.35, alpha: 1).setFill()
            // 零件主体（对应 bbox (0.2,0.2)-(0.8,0.8)）
            context.fill(CGRect(x: 128, y: 128, width: 384, height: 384))
            if withDefect {
                // 模拟错漏装：主体一角出现黑块（缺件/异物）
                UIColor.black.setFill()
                context.fill(CGRect(x: 440, y: 440, width: 60, height: 60))
            }
        }
    }

    /// 与合成图一致的归一化轮廓点（矩形角点）
    private let rectPoints: [CGPoint] = [
        CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.8, y: 0.2),
        CGPoint(x: 0.8, y: 0.8), CGPoint(x: 0.2, y: 0.8)
    ]

    func testIdenticalImagesYieldPerfectMatch() {
        let image = syntheticImage(withDefect: false)
        let outcome = ReferenceMatchService.match(
            detectionImage: image, sampleImage: image,
            detectionPoints: rectPoints, referencePoints: rectPoints
        )
        XCTAssertEqual(outcome.contourSimilarity, 1.0, accuracy: 1e-9)
        XCTAssertGreaterThan(outcome.imageSimilarity, 0.99, "同图应几乎无差异")
        XCTAssertTrue(outcome.diffRegions.isEmpty, "同图不应有显著差异区域")
        XCTAssertEqual(outcome.score, 0, accuracy: 1e-6)
        XCTAssertEqual(outcome.verdict, .ok)
    }

    func testLocalDefectIsDetectedAndMarked() {
        let sample = syntheticImage(withDefect: false)
        let detection = syntheticImage(withDefect: true)
        let outcome = ReferenceMatchService.match(
            detectionImage: detection, sampleImage: sample,
            detectionPoints: rectPoints, referencePoints: rectPoints
        )
        XCTAssertLessThan(outcome.imageSimilarity, 0.99, "局部缺陷应降低图像相似度")
        XCTAssertFalse(outcome.diffRegions.isEmpty, "局部缺陷应标注差异区域")
        XCTAssertGreaterThan(outcome.score, 0)
        // 标注区域应位于缺陷附近（右下象限）
        let region = outcome.diffRegions.first!
        XCTAssertGreaterThan(region.midX, 0.5)
        XCTAssertGreaterThan(region.midY, 0.5)
    }

    /// 模板区域限定比对（参考设备工作流）：缺陷区域被框选时，区域外内容不稀释分数，
    /// 小缺陷也能判 NG——这正是"框选检测区域"的意义
    func testRegionLimitedCompareCatchesSmallDefect() {
        let sample = syntheticImage(withDefect: false)
        let detection = syntheticImage(withDefect: true)
        let defectRegion = CGRect(x: 0.62, y: 0.62, width: 0.22, height: 0.22)
        let outcome = ReferenceMatchService.match(
            detectionImage: detection, sampleImage: sample,
            detectionPoints: rectPoints, referencePoints: rectPoints,
            regions: [defectRegion], thresholdScore: 400
        )
        XCTAssertGreaterThan(outcome.score, 300, "区域限定后局部缺陷应显著拉高差异分")
        XCTAssertEqual(outcome.verdict, .ng, "分数超过阈值 → 不合格")
    }

    func testVerdictRules() {
        // 分数 ≥ 阈值 → NG
        XCTAssertEqual(ReferenceMatchService.verdict(score: 400, thresholdScore: 400), .ng)
        XCTAssertEqual(ReferenceMatchService.verdict(score: 800, thresholdScore: 400), .ng)
        // 60%–100% 阈值 → 复核
        XCTAssertEqual(ReferenceMatchService.verdict(score: 300, thresholdScore: 400), .review)
        XCTAssertEqual(ReferenceMatchService.verdict(score: 240, thresholdScore: 400), .review)
        // < 60% 阈值 → OK
        XCTAssertEqual(ReferenceMatchService.verdict(score: 100, thresholdScore: 400), .ok)
        XCTAssertEqual(ReferenceMatchService.verdict(score: 0, thresholdScore: 400), .ok)
        // 阈值可调语义
        XCTAssertEqual(ReferenceMatchService.verdict(score: 250, thresholdScore: 500), .ok)
        XCTAssertEqual(ReferenceMatchService.verdict(score: 350, thresholdScore: 500), .review)
    }

    func testRegionEncodeDecodeRoundTrip() {
        let regions = [
            CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
            CGRect(x: 0.6, y: 0.6, width: 0.15, height: 0.15)
        ]
        let json = ReferenceMatchService.encodeRegions(regions)
        let decoded = ReferenceMatchService.decodeRegions(json)
        XCTAssertEqual(decoded.count, 2)
        XCTAssertEqual(decoded[0].origin.x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(decoded[0].size.width, 0.3, accuracy: 1e-9)
        XCTAssertEqual(decoded[1].origin.y, 0.6, accuracy: 1e-9)
        XCTAssertTrue(ReferenceMatchService.decodeRegions("[]").isEmpty)
        XCTAssertTrue(ReferenceMatchService.decodeRegions("bad json").isEmpty)
    }

    func testMergeAdjacentRegions() {
        let regions: [CGRect] = [
            CGRect(x: 0.25, y: 0.25, width: 0.125, height: 0.125),
            CGRect(x: 0.375, y: 0.25, width: 0.125, height: 0.125),
            CGRect(x: 0.75, y: 0.75, width: 0.125, height: 0.125)
        ]
        let merged = ImageDiffEngine.mergeAdjacent(regions)
        XCTAssertEqual(merged.count, 2, "相邻块应合并，不相邻块保持独立")
        XCTAssertEqual(merged[0].width, 0.25, accuracy: 1e-9)
        XCTAssertEqual(merged[0].height, 0.125, accuracy: 1e-9)
    }

    func testPixelBufferIsNotVerticallyFlipped() throws {
        // 上半暗、下半亮 → 缓冲亮度网格 y=0（顶部）应为暗。
        // 回归测试：ImageUtils.pixelBuffer 曾漏 CG 坐标系翻转，
        // 缓冲上下颠倒导致描边/孔/自动框选纵向镜像（真机"位置不对"根因）
        let size = CGSize(width: 100, height: 100)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 50, width: 100, height: 50))
        }
        let cg = try XCTUnwrap(image.cgImage)
        let buffer = try XCTUnwrap(ImageUtils.pixelBuffer(from: cg, width: 100, height: 100))
        let grid = try XCTUnwrap(ImageDiffEngine.luminanceGrid(from: buffer, size: 100))
        let topMean = grid[0..<(100 * 50)].reduce(0, +) / Float(100 * 50)
        let bottomMean = grid[(100 * 50)..<10000].reduce(0, +) / Float(100 * 50)
        XCTAssertLessThan(topMean, bottomMean, "视觉上半（暗）应落在网格顶部（y=0）")
    }

    func testNormalizeInvariantToBrightness() {
        var base = [Float](repeating: 100, count: 64)
        for i in base.indices { base[i] += Float(i % 8) * 10 }
        let bright = base.map { $0 * 2 + 50 }
        let a = ImageDiffEngine.normalize(base)
        let b = ImageDiffEngine.normalize(bright)
        for i in a.indices {
            XCTAssertEqual(a[i], b[i], accuracy: 1e-4, "亮度归一化后应一致")
        }
    }
}
