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

    func testBackgroundInterferenceIgnored() {
        // 背景干扰：暗背景 + 边框角上一块亮干扰斑（与背景色差异大）；
        // 背景颜色模型（中位数鲁棒统计）应把零件识别为唯一目标
        var g = [Float](repeating: 20, count: size * size)  // 暗背景
        for y in 2..<30 {                                    // 亮干扰斑（贴边框）
            for x in 2..<30 { g[y * size + x] = 180 }
        }
        for y in 40..<100 {                                  // 亮零件（中心）
            for x in 40..<100 { g[y * size + x] = 200 }
        }
        let outline = ObjectSegmenter.outline(fromGray: g, width: size, height: size)
        XCTAssertNotNil(outline, "背景干扰不应导致分割失败")
        let xs = outline!.map(\.x), ys = outline!.map(\.y)
        XCTAssertEqual(xs.min()!, 39.5 / 127, accuracy: 1.0 / 127, "轮廓应贴合零件而非干扰斑")
        XCTAssertEqual(xs.max()!, 99.5 / 127, accuracy: 1.0 / 127)
        XCTAssertEqual(ys.min()!, 39.5 / 127, accuracy: 1.0 / 127)
        XCTAssertEqual(ys.max()!, 99.5 / 127, accuracy: 1.0 / 127)
    }

    func testLetterboxGrayBarsAreBackground() {
        // letterbox 灰条（114）环绕 + 暗零件：灰条必须判为背景，零件轮廓不受影响
        var g = [Float](repeating: 114, count: size * size)
        for y in 24..<104 {
            for x in 24..<104 { g[y * size + x] = 40 }
        }
        let outline = ObjectSegmenter.outline(fromGray: g, width: size, height: size)
        XCTAssertNotNil(outline)
        let xs = outline!.map(\.x), ys = outline!.map(\.y)
        XCTAssertEqual(xs.min()!, 23.5 / 127, accuracy: 1.0 / 127)
        XCTAssertEqual(xs.max()!, 103.5 / 127, accuracy: 1.0 / 127)
        XCTAssertEqual(ys.min()!, 23.5 / 127, accuracy: 1.0 / 127)
        XCTAssertEqual(ys.max()!, 103.5 / 127, accuracy: 1.0 / 127)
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

    func testCenteredPartBeatsBiggerBorderNoise() {
        // 多候选打分（真机"最大连通域=背景团块"根因）：
        // 贴边的大干扰斑面积更大，旧"只取最大连通域"会选它；
        // 打分制应选中心的小零件（触边惩罚 + 中心接近）
        var g = [Float](repeating: 20, count: size * size)   // 暗背景
        for y in 0..<50 {                                     // 大亮干扰斑（贴左上角边，45×50）
            for x in 0..<45 { g[y * size + x] = 180 }
        }
        for y in 50..<90 {                                    // 亮零件（中心偏右下，40×40）
            for x in 50..<90 { g[y * size + x] = 200 }
        }
        let outline = ObjectSegmenter.outline(fromGray: g, width: size, height: size)
        XCTAssertNotNil(outline, "打分制应选出中心零件而非贴边干扰斑")
        let xs = outline!.map(\.x), ys = outline!.map(\.y)
        XCTAssertEqual(xs.min()!, 49.5 / 127, accuracy: 1.5 / 127, "轮廓应贴合零件而非干扰斑")
        XCTAssertEqual(xs.max()!, 89.5 / 127, accuracy: 1.5 / 127)
        XCTAssertEqual(ys.min()!, 49.5 / 127, accuracy: 1.5 / 127)
        XCTAssertEqual(ys.max()!, 89.5 / 127, accuracy: 1.5 / 127)
    }

    func testOffCenterPartStillSelected() {
        // 零件不在画面中心（手持拍摄偏移）——打分制按"中心接近"排序仍应选中
        // （旧中心 9 点采样多数决在零件占画布一角时会误判类别）
        var g = [Float](repeating: 220, count: size * size)
        for y in 15..<55 {                                     // 暗零件在左上角
            for x in 15..<55 { g[y * size + x] = 30 }
        }
        let outline = ObjectSegmenter.outline(fromGray: g, width: size, height: size)
        XCTAssertNotNil(outline, "偏角零件也应被选中")
        let xs = outline!.map(\.x), ys = outline!.map(\.y)
        XCTAssertEqual(xs.min()!, 14.5 / 127, accuracy: 1.5 / 127)
        XCTAssertEqual(xs.max()!, 54.5 / 127, accuracy: 1.5 / 127)
        XCTAssertEqual(ys.min()!, 14.5 / 127, accuracy: 1.5 / 127)
        XCTAssertEqual(ys.max()!, 54.5 / 127, accuracy: 1.5 / 127)
    }

    func testTopComponentsReturnsByArea() {
        // 三个不相连方块：topComponents 应按面积降序返回
        var mask = [Bool](repeating: false, count: 32 * 32)
        func fill(_ x0: Int, _ y0: Int, _ w: Int, _ h: Int) {
            for y in y0..<(y0 + h) {
                for x in x0..<(x0 + w) { mask[y * 32 + x] = true }
            }
        }
        fill(2, 2, 3, 3)    // 9
        fill(10, 10, 8, 8)  // 64
        fill(25, 25, 4, 4)  // 16
        let top = ObjectSegmenter.topComponents(mask, width: 32, height: 32, maxCount: 2)
        XCTAssertEqual(top.count, 2)
        XCTAssertEqual(top[0].count, 64, "最大连通域应排第一")
        XCTAssertEqual(top[1].count, 16)
    }
}
