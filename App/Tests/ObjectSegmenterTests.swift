import XCTest
@testable import AutoCheckAI

/// 阈值分割描边测试（合成网格，CI 确定性断言）：
/// "不能准确描边"的修复——工业件与背景对比明显时分割描边应贴合物件轮廓。
final class ObjectSegmenterTests: XCTestCase {

    private let size = 128

    /// 构造灰度网格：背景亮度 bg，矩形亮度 obj
    private func grid(bg: Float, rect: (x: Int, y: Int, w: Int, h: Int), obj: Float) -> [Float] {
        var g = [Float](repeating: bg, count: size * size)
        for y in rect.y..<(rect.y + rect.h) {
            for x in rect.x..<(rect.x + rect.w) {
                g[y * size + x] = obj
            }
        }
        return g
    }

    func testDarkRectOnLightBackground() throws {
        let g = grid(bg: 220, rect: (20, 24, 80, 60), obj: 20)
        let outline = try XCTUnwrap(ObjectSegmenter.outline(fromGray: g, width: size, height: size))
        XCTAssertGreaterThanOrEqual(outline.count, 8)
        let xs = outline.map(\.x), ys = outline.map(\.y)
        // 外接框 ≈ 矩形位置（±2 像素网格容差）
        XCTAssertEqual(xs.min()!, Double(20) / 127, accuracy: 3.0 / 127)
        XCTAssertEqual(xs.max()!, Double(99) / 127, accuracy: 3.0 / 127)
        XCTAssertEqual(ys.min()!, Double(24) / 127, accuracy: 3.0 / 127)
        XCTAssertEqual(ys.max()!, Double(83) / 127, accuracy: 3.0 / 127)
    }

    func testLightRectOnDarkBackground() {
        // 亮目标/暗背景（背景类判定方向相反）
        let g = grid(bg: 20, rect: (30, 30, 70, 70), obj: 220)
        let outline = ObjectSegmenter.outline(fromGray: g, width: size, height: size)
        XCTAssertNotNil(outline, "背景类判定应自动识别与边缘连通的类")
        let xs = outline!.map(\.x), ys = outline!.map(\.y)
        XCTAssertEqual(xs.min()!, Double(30) / 127, accuracy: 3.0 / 127)
        XCTAssertEqual(ys.max()!, Double(99) / 127, accuracy: 3.0 / 127)
    }

    func testBlankImageReturnsNil() {
        let g = [Float](repeating: 200, count: size * size)
        XCTAssertNil(ObjectSegmenter.outline(fromGray: g, width: size, height: size))
    }

    func testLargestObjectWins() {
        // 大小两个矩形：描边应贴大矩形
        let g1 = grid(bg: 220, rect: (10, 10, 20, 20), obj: 20)
        var g = g1
        for y in 40..<110 {
            for x in 30..<100 {
                g[y * size + x] = 20
            }
        }
        let outline = ObjectSegmenter.outline(fromGray: g, width: size, height: size)!
        let xs = outline.map(\.x), ys = outline.map(\.y)
        XCTAssertEqual(xs.min()!, Double(30) / 127, accuracy: 3.0 / 127)
        XCTAssertEqual(xs.max()!, Double(99) / 127, accuracy: 3.0 / 127)
        XCTAssertEqual(ys.min()!, Double(40) / 127, accuracy: 3.0 / 127)
        XCTAssertEqual(ys.max()!, Double(109) / 127, accuracy: 3.0 / 127)
    }

    func testPartFillingFrameIsNotBackground() {
        // 零件占满画面（4..124 全暗、触边），四角为背景——
        // 旧"触边=背景"规则会误判；新中心采样多数决应选中零件
        var g = [Float](repeating: 220, count: size * size)
        for y in 4..<124 {
            for x in 4..<124 {
                g[y * size + x] = 40
            }
        }
        let outline = ObjectSegmenter.outline(fromGray: g, width: size, height: size)
        XCTAssertNotNil(outline, "占满画面的零件不应被判为背景")
        let xs = outline!.map(\.x), ys = outline!.map(\.y)
        XCTAssertEqual(xs.min()!, 4.0 / 127, accuracy: 3.0 / 127)
        XCTAssertEqual(xs.max()!, 123.0 / 127, accuracy: 3.0 / 127)
        XCTAssertEqual(ys.min()!, 4.0 / 127, accuracy: 3.0 / 127)
        XCTAssertEqual(ys.max()!, 123.0 / 127, accuracy: 3.0 / 127)
    }

    func testMarchingSquaresHugsPartBoundary() {
        // 行进方块在 0.5 格边界提取轮廓——外接框应精确贴合矩形外缘
        //（格心追踪会内缩半格，真机"轮廓收窄"根因）
        let g = grid(bg: 220, rect: (20, 24, 80, 60), obj: 20)
        let outline = ObjectSegmenter.outline(fromGray: g, width: size, height: size)!
        let xs = outline.map(\.x), ys = outline.map(\.y)
        XCTAssertEqual(xs.min()!, 19.5 / 127, accuracy: 0.6 / 127)
        XCTAssertEqual(xs.max()!, 99.5 / 127, accuracy: 0.6 / 127)
        XCTAssertEqual(ys.min()!, 23.5 / 127, accuracy: 0.6 / 127)
        XCTAssertEqual(ys.max()!, 83.5 / 127, accuracy: 0.6 / 127)
    }

    func testTouchesBorderDetection() {
        // 全黑（暗类触边）→ 暗类应为背景
        let allDark = [Bool](repeating: true, count: 16)
        XCTAssertTrue(ObjectSegmenter.touchesBorder(allDark, width: 4, height: 4))
        // 中央块不触边
        var center = [Bool](repeating: false, count: 16)
        center[5] = true
        center[6] = true
        center[9] = true
        XCTAssertFalse(ObjectSegmenter.touchesBorder(center, width: 4, height: 4))
    }
}
