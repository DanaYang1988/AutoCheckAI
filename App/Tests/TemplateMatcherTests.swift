import XCTest
@testable import AutoCheckAI

/// NCC 模板区域匹配测试（真实照片杂乱背景下的定位鲁棒性）。
final class TemplateMatcherTests: XCTestCase {

    /// 64×64 检测图：确定性噪声底 + 结构化图案（位置 offset）
    private func scene(offsetX: Int, offsetY: Int, pattern: (Int, Int) -> Float) -> [Float] {
        let size = 64
        var grid = [Float](repeating: 0, count: size * size)
        var seed: UInt64 = 42
        for i in grid.indices {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            grid[i] = Float(seed % 60) + 20
        }
        for y in offsetY..<(offsetY + 16) {
            for x in offsetX..<(offsetX + 16) {
                grid[y * size + x] = pattern(x - offsetX, y - offsetY)
            }
        }
        return grid
    }

    /// 结构化图案 A（强方差）
    private func patternA(_ x: Int, _ y: Int) -> Float {
        Float(30 + (x + y) % 5 * 60)
    }

    /// 图案 B（与 A 不同的结构）
    private func patternB(_ x: Int, _ y: Int) -> Float {
        Float(200 - (x % 3) * 50 - (y % 2) * 30)
    }

    func testIdenticalImageScoresOne() {
        let image = scene(offsetX: 20, offsetY: 30, pattern: patternA)
        let match = TemplateMatcher.locate(
            template: image, templateWidth: 64, templateHeight: 64,
            in: image, imageWidth: 64, imageHeight: 64
        )
        XCTAssertNotNil(match)
        XCTAssertEqual(match!.score, 1.0, accuracy: 1e-4, "同图应完美匹配")
    }

    func testFindsPatchInsideNoise() {
        // 模板 = 16×16 图案 A；检测图 = 噪声 + 图案 A 在 (20,30)
        var template = [Float](repeating: 0, count: 16 * 16)
        for y in 0..<16 {
            for x in 0..<16 { template[y * 16 + x] = patternA(x, y) }
        }
        let image = scene(offsetX: 20, offsetY: 30, pattern: patternA)
        let match = TemplateMatcher.locate(
            template: template, templateWidth: 16, templateHeight: 16,
            in: image, imageWidth: 64, imageHeight: 64
        )
        XCTAssertNotNil(match, "应能在噪声图中找到图案")
        XCTAssertEqual(match!.x, 20, "定位偏移应精确")
        XCTAssertEqual(match!.y, 30)
        XCTAssertGreaterThan(match!.score, 0.85, "匹配分数应高")
    }

    func testMismatchedTemplateScoresLow() {
        // 模板 = 图案 A；检测图 = 图案 B → 分数低
        var template = [Float](repeating: 0, count: 16 * 16)
        for y in 0..<16 {
            for x in 0..<16 { template[y * 16 + x] = patternA(x, y) }
        }
        let image = scene(offsetX: 20, offsetY: 30, pattern: patternB)
        let match = TemplateMatcher.locate(
            template: template, templateWidth: 16, templateHeight: 16,
            in: image, imageWidth: 64, imageHeight: 64
        )
        XCTAssertNotNil(match)
        XCTAssertLessThan(match!.score, 0.6, "不同图案应低分")
    }

    func testLiveTemplatePatchFromRegion() throws {
        // 正方形图（无 letterbox 偏移）+ 区域 0.25-0.75 → 画布 32..96 →
        // 补丁 65 宽被钳制到 64
        let size = CGSize(width: 100, height: 100)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            UIColor(white: 0.6, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let patch = try XCTUnwrap(ImageDiffEngine.liveTemplatePatch(
            sampleImage: image,
            regions: [CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)],
            contourPoints: []
        ))
        XCTAssertEqual(patch.width, 64)
        XCTAssertEqual(patch.height, 64)
        XCTAssertEqual(patch.patch.count, 64 * 64)
    }

    func testLiveTemplatePatchFromContourFallback() throws {
        let size = CGSize(width: 100, height: 100)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            UIColor(white: 0.6, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        // 轮廓包围盒 0.25-0.75（外扩 10% → 0.225-0.775 → 画布 28.8..99.2 → 71 宽钳制 64）
        let contour: [CGPoint] = [
            CGPoint(x: 0.25, y: 0.25), CGPoint(x: 0.75, y: 0.25),
            CGPoint(x: 0.75, y: 0.75), CGPoint(x: 0.25, y: 0.75)
        ]
        let patch = try XCTUnwrap(ImageDiffEngine.liveTemplatePatch(
            sampleImage: image, regions: [], contourPoints: contour
        ))
        XCTAssertEqual(patch.width, 64)
        XCTAssertEqual(patch.height, 64)
    }

    func testSmoothOutlineKeepsShape() {
        let square: [CGPoint] = [
            CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.8, y: 0.2),
            CGPoint(x: 0.8, y: 0.8), CGPoint(x: 0.2, y: 0.8)
        ]
        let smoothed = ReferenceMatchService.smoothOutline(square)
        XCTAssertLessThanOrEqual(smoothed.count, 256, "平滑后应降采样")
        XCTAssertGreaterThan(smoothed.count, 4)
        let xs = smoothed.map(\.x), ys = smoothed.map(\.y)
        // 平滑向内收缩（Chaikin 特性），外接框应仍在原框内且不塌缩
        XCTAssertGreaterThan(xs.min()!, 0.15)
        XCTAssertLessThan(xs.max()!, 0.85)
        XCTAssertGreaterThan(ys.min()!, 0.15)
        XCTAssertLessThan(ys.max()!, 0.85)
        // 短点不平滑
        XCTAssertEqual(ReferenceMatchService.smoothOutline([CGPoint(x: 0, y: 0)]).count, 1)
    }

    func testPointInPolygon() {
        let square: [CGPoint] = [
            CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.8, y: 0.2),
            CGPoint(x: 0.8, y: 0.8), CGPoint(x: 0.2, y: 0.8)
        ]
        XCTAssertTrue(ReferenceMatchService.pointInPolygon(CGPoint(x: 0.5, y: 0.5), polygon: square), "内部点应在多边形内")
        XCTAssertTrue(ReferenceMatchService.pointInPolygon(CGPoint(x: 0.21, y: 0.79), polygon: square))
        XCTAssertFalse(ReferenceMatchService.pointInPolygon(CGPoint(x: 0.9, y: 0.5), polygon: square), "外部点应被剔除")
        XCTAssertFalse(ReferenceMatchService.pointInPolygon(CGPoint(x: 0.5, y: 0.9), polygon: square))
        XCTAssertFalse(ReferenceMatchService.pointInPolygon(CGPoint(x: 0.5, y: 0.5), polygon: []), "空多边形不包含任何点")
    }

    func testRejectsInvalidSizes() {
        XCTAssertNil(TemplateMatcher.locate(template: [1], templateWidth: 2, templateHeight: 2, in: [1, 2, 3, 4], imageWidth: 2, imageHeight: 2))
        XCTAssertNil(TemplateMatcher.locate(template: [1, 2, 3, 4], templateWidth: 2, templateHeight: 2, in: [1, 2], imageWidth: 2, imageHeight: 1))
    }
}
