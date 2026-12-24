import XCTest
@testable import AutoCheckAI

/// 孔特征识别与比对测试（协议：开孔未开/多开孔/堵塞）。
/// 合成网格：暗色零件 + 亮色背景，孔 = 零件内部的亮色连通域。
final class HoleDetectorTests: XCTestCase {

    private let size = 128

    /// 基础场景：零件矩形 + 可选孔列表（孔为亮色）
    private func makeGrid(holes: [(x: Int, y: Int, w: Int, h: Int)] = [], notch: Bool = false, speck: (Int, Int)? = nil) -> [Float] {
        var g = [Float](repeating: 220, count: size * size)  // 背景亮
        for y in 20..<108 {                                    // 零件暗
            for x in 20..<108 {
                g[y * size + x] = 40
            }
        }
        for h in holes {                                        // 孔 = 零件内亮色
            for y in h.y..<(h.y + h.h) {
                for x in h.x..<(h.x + h.w) {
                    g[y * size + x] = 220
                }
            }
        }
        if notch {                                              // 缺口：亮色从孔连到边缘
            for y in 40..<56 {
                for x in 56..<128 {
                    g[y * size + x] = 220
                }
            }
        }
        if let s = speck {                                      // 小噪点（亮色 2×2）
            g[s.1 * size + s.0] = 220
            g[s.1 * size + s.0 + 1] = 220
            g[(s.1 + 1) * size + s.0] = 220
            g[(s.1 + 1) * size + s.0 + 1] = 220
        }
        return g
    }

    private func hole(_ x: Double, _ y: Double, _ area: Double) -> HoleDetector.DetectedHole {
        HoleDetector.DetectedHole(center: CGPoint(x: x, y: y), relativeArea: area)
    }

    func testDetectsTwoHoles() {
        let g = makeGrid(holes: [(40, 40, 16, 16), (70, 50, 12, 12)])
        let holes = HoleDetector.detect(fromGray: g, width: size, height: size)
        XCTAssertEqual(holes.count, 2)
        XCTAssertEqual(holes[0].center.x, 48.0 / 127, accuracy: 2.0 / 127)
        XCTAssertEqual(holes[0].center.y, 48.0 / 127, accuracy: 2.0 / 127)
        XCTAssertEqual(holes[1].center.x, 76.0 / 127, accuracy: 2.0 / 127)
        XCTAssertEqual(holes[1].center.y, 56.0 / 127, accuracy: 2.0 / 127)
        // 半径 = sqrt(面积/π)/127，标注比例贴合实际孔大小
        XCTAssertEqual(holes[0].radius, sqrt(256.0 / Double.pi) / 127, accuracy: 1e-3)
        XCTAssertEqual(holes[0].kind, .hole)
    }

    func testNotchTouchingBorderIsNotHole() {
        // 缺口把孔连到画布边缘 → 该分量触边，不算孔
        let g = makeGrid(holes: [(40, 40, 16, 16)], notch: true)
        let holes = HoleDetector.detect(fromGray: g, width: size, height: size)
        XCTAssertTrue(holes.isEmpty, "与边缘连通的开口不是孔（开孔未开判定的反面）")
    }

    func testSolidPartHasNoHoles() {
        let g = makeGrid()
        XCTAssertTrue(HoleDetector.detect(fromGray: g, width: size, height: size).isEmpty)
    }

    func testSpeckIsFiltered() {
        // 单像素亮噪点（面积 1 < 最小 6）应被过滤
        var g = makeGrid()
        g[60 * size + 60] = 220
        XCTAssertTrue(HoleDetector.detect(fromGray: g, width: size, height: size).isEmpty)
    }

    func testLowContrastTextureIsFiltered() {
        // 3×3 低对比斑块（灰度 70，非背景色 → 螺柱路径，对比 30 ≤ 60）→ 过滤
        // （真机"222 旁边噪点太多 / 零件上没有孔不要硬标"的根因）
        var g = makeGrid()
        for y in 60..<63 {
            for x in 60..<63 { g[y * size + x] = 70 }
        }
        XCTAssertTrue(HoleDetector.detect(fromGray: g, width: size, height: size).isEmpty,
                      "低对比纹理斑应被过滤")
    }

    func testTexturedPartHasNoFakeHoles() {
        // 零件表面撒多块纹理斑（非背景色、对比不足）→ 一律不标——
        // 真机"零件上没有孔不要硬标"
        var g = makeGrid()
        for (y0, x0) in [(30, 30), (50, 40), (70, 80), (90, 35), (40, 90)] {
            for y in y0..<(y0 + 3) {
                for x in x0..<(x0 + 3) { g[y * size + x] = 75 }
            }
        }
        XCTAssertTrue(HoleDetector.detect(fromGray: g, width: size, height: size).isEmpty,
                      "纹理斑不是孔也不是螺柱，不应硬标")
    }

    func testTinyFeaturesDetectedWhenMinAreaLowered() {
        // 极小特征：默认最小面积 6 会滤掉 2×2；把该零件 minHoleArea 调到 2
        // 重新识别即可检出（宁可漏标，用户可手动补——误标只能手动删）
        var g = makeGrid()
        for y in 40..<42 {
            for x in 40..<42 { g[y * size + x] = 220 }
            for x in 80..<82 { g[y * size + x] = 220 }
        }
        XCTAssertTrue(HoleDetector.detect(fromGray: g, width: size, height: size).isEmpty,
                      "默认门槛下 2×2 特征不标（防硬标）")
        let features = HoleDetector.detect(fromGray: g, width: size, height: size, minArea: 2)
        XCTAssertEqual(features.count, 2, "minHoleArea 调小后 2×2 小特征检出")
        XCTAssertEqual(features[0].center.x, 41.0 / 127, accuracy: 2.0 / 127)
        XCTAssertEqual(features[1].center.x, 81.0 / 127, accuracy: 2.0 / 127)
    }

    func testIrregularSlitIsDetectedAsFeature() {
        // 2×14 长条缺口（不规则形状）——用户要求方孔/椭圆孔/不规则孔都识别，
        // 圆度过滤已移除，长条特征应被检出
        var g = makeGrid()
        for y in 60..<74 {
            for x in 60..<62 {
                g[y * size + x] = 220
            }
        }
        let features = HoleDetector.detect(fromGray: g, width: size, height: size)
        XCTAssertEqual(features.count, 1, "不规则长条特征应被检出")
        XCTAssertEqual(features[0].kind, .hole)
    }

    func testTwoConnectedStudsAreSplit() {
        // 两个 8×8 螺柱被 2×4 桥接 → 包围盒 21×8（长宽比 2.6）→ 应拆成两个特征
        var g = makeGrid()
        for y in 60..<68 {
            for x in 50..<58 { g[y * size + x] = 120 }
            for x in 63..<71 { g[y * size + x] = 120 }
        }
        for y in 62..<66 {
            for x in 58..<60 { g[y * size + x] = 120 }
        }
        let features = HoleDetector.detect(fromGray: g, width: size, height: size)
        XCTAssertEqual(features.count, 2, "两个被桥接的螺柱应拆分为两个特征")
        XCTAssertTrue(features.allSatisfy { $0.kind == .stud })
        XCTAssertEqual(features[0].center.x, 54.0 / 127, accuracy: 2.0 / 127)
        XCTAssertEqual(features[1].center.x, 67.0 / 127, accuracy: 2.0 / 127)
    }

    func testBrightStudDetected() {
        // 焊接螺柱：零件表面异色凸台（8×8 中灰块，与背景灰阶差异 > 50 → 螺柱类）
        var g = makeGrid()
        for y in 60..<68 {
            for x in 60..<68 {
                g[y * size + x] = 120
            }
        }
        let features = HoleDetector.detect(fromGray: g, width: size, height: size)
        XCTAssertEqual(features.count, 1, "异色凸台（螺柱）应被检出")
        XCTAssertEqual(features[0].kind, .stud)
        XCTAssertEqual(features[0].center.x, 64.0 / 127, accuracy: 2.0 / 127)
        XCTAssertEqual(features[0].center.y, 64.0 / 127, accuracy: 2.0 / 127)
    }

    func testMinHoleAreaAdjustable() {
        // 10×10 孔：默认最小面积 6 → 面积 100 通过 ✓；minArea=200 时被滤除
        let g = makeGrid(holes: [(50, 50, 10, 10)])
        let defaultResult = HoleDetector.detect(fromGray: g, width: size, height: size)
        XCTAssertEqual(defaultResult.count, 1, "100 面积 > 默认 6 应检出")
        let strictResult = HoleDetector.detect(fromGray: g, width: size, height: size, minArea: 200)
        XCTAssertTrue(strictResult.isEmpty, "最小孔面积调到 200 后 10×10 孔应被滤除")
    }

    func testThreeConnectedStudsAreSplit() {
        // 三个 8×8 螺柱被两段 2×4 桥接 → 一个 38×8 分量（长宽比 4.75）
        // 递归对半拆分应拆出三个特征（旧逻辑只拆一次会剩 1+2 粘连）
        var g = makeGrid()
        for y in 60..<68 {
            for x in 40..<48 { g[y * size + x] = 120 }
            for x in 55..<63 { g[y * size + x] = 120 }
            for x in 70..<78 { g[y * size + x] = 120 }
        }
        for y in 62..<66 {
            for x in 48..<50 { g[y * size + x] = 120 }
            for x in 63..<65 { g[y * size + x] = 120 }
        }
        let features = HoleDetector.detect(fromGray: g, width: size, height: size)
        XCTAssertEqual(features.count, 3, "三个被桥接的螺柱应拆分为三个特征")
        XCTAssertTrue(features.allSatisfy { $0.kind == .stud })
        XCTAssertEqual(features[0].center.x, 44.0 / 127, accuracy: 3.0 / 127)
        XCTAssertEqual(features[1].center.x, 59.0 / 127, accuracy: 3.0 / 127)
        XCTAssertEqual(features[2].center.x, 74.0 / 127, accuracy: 3.0 / 127)
    }

    func testLowContrastHoleOnSimilarBackgroundDetected() {
        // 深零件 + 深背景（分离度小 60）：孔须露背景色且对比 ≥ max(20, 0.7×60)=42
        var g = [Float](repeating: 120, count: size * size)   // 中灰背景
        for y in 20..<108 {                                    // 深灰零件
            for x in 20..<108 { g[y * size + x] = 60 }
        }
        for y in 50..<62 {                                     // 孔（对比 50 ≥ 42）
            for x in 50..<62 { g[y * size + x] = 110 }
        }
        let features = HoleDetector.detect(fromGray: g, width: size, height: size)
        XCTAssertEqual(features.count, 1, "露背景色的通孔应检出")
        XCTAssertEqual(features[0].kind, .hole)
        // 半对比孔（对比 35 < 42）不标——宁可漏标不可硬标
        var g2 = g
        for y in 50..<62 {
            for x in 50..<62 { g2[y * size + x] = 95 }
        }
        XCTAssertTrue(HoleDetector.detect(fromGray: g2, width: size, height: size).isEmpty,
                      "半对比斑不是通孔，不应硬标")
    }

    func testMinHoleAreaLoweredFindsTinyRealHoles() {
        // minHoleArea=2 时：2×2 低对比噪点（非背景色→螺柱路径→对比 30 不达标）
        // 仍滤除；2×2 高对比通孔（露背景色）检出
        var g = makeGrid()
        for y in 40..<42 {
            for x in 40..<42 { g[y * size + x] = 70 }   // 非背景色噪点
            for x in 80..<82 { g[y * size + x] = 220 }  // 通孔
        }
        let features = HoleDetector.detect(fromGray: g, width: size, height: size, minArea: 2)
        XCTAssertEqual(features.count, 1, "噪点滤除，真实小孔检出")
        XCTAssertEqual(features[0].center.x, 81.0 / 127, accuracy: 2.0 / 127)
    }

    func testLargeEnclosedGapIsNotFeature() {
        // 零件臂间的大缺口（面积 > 零件 5%）不是孔——描边应绕行而非标注
        var g = makeGrid()
        for y in 40..<88 {                                    // 40×48 大缺口
            for x in 44..<84 { g[y * size + x] = 220 }
        }
        let features = HoleDetector.detect(fromGray: g, width: size, height: size)
        XCTAssertTrue(features.isEmpty, "零件臂间缺口不是孔特征")
    }

    // MARK: - 模板比对

    func testIdenticalHolesNoIssues() {
        let template = [hole(0.4, 0.4, 0.02), hole(0.6, 0.5, 0.015)]
        let comparison = HoleDetector.compare(template: template, detection: template)
        XCTAssertFalse(comparison.hasIssues)
        XCTAssertEqual(comparison.templateCount, 2)
        XCTAssertEqual(comparison.detectionCount, 2)
    }

    func testMissingHoleDetected() {
        let template = [hole(0.4, 0.4, 0.02), hole(0.6, 0.5, 0.015)]
        let detection = [hole(0.4, 0.4, 0.02)]
        let comparison = HoleDetector.compare(template: template, detection: detection)
        XCTAssertEqual(comparison.issues.count, 1)
        if case .missing = comparison.issues[0] {} else {
            XCTFail("应为缺孔")
        }
    }

    func testExtraHoleDetected() {
        let template = [hole(0.4, 0.4, 0.02)]
        let detection = [hole(0.4, 0.4, 0.02), hole(0.7, 0.6, 0.01)]
        let comparison = HoleDetector.compare(template: template, detection: detection)
        XCTAssertEqual(comparison.issues.count, 1)
        if case .extra = comparison.issues[0] {} else {
            XCTFail("应为多孔")
        }
    }

    func testBlockedHoleDetected() {
        // 检测孔面积 < 模板 50% → 堵孔
        let template = [hole(0.4, 0.4, 0.03)]
        let detection = [hole(0.4, 0.4, 0.01)]
        let comparison = HoleDetector.compare(template: template, detection: detection)
        XCTAssertEqual(comparison.issues.count, 1)
        if case .blocked = comparison.issues[0] {} else {
            XCTFail("应为堵孔")
        }
    }

    func testOffsetHoleDetected() {
        // 位置偏移 0.08（> 0.06 容差，< 0.12 匹配容差）→ 孔偏
        let template = [hole(0.4, 0.4, 0.02)]
        let detection = [hole(0.4, 0.48, 0.02)]
        let comparison = HoleDetector.compare(template: template, detection: detection)
        XCTAssertEqual(comparison.issues.count, 1)
        if case .offset = comparison.issues[0] {} else {
            XCTFail("应为孔偏")
        }
    }

    func testHoleEncodeDecodeRoundTrip() {
        let holes = [hole(0.123, 0.456, 0.02), hole(0.789, 0.321, 0.015)]
        let json = ReferenceMatchService.encodeHoles(holes)
        let decoded = ReferenceMatchService.decodeHoles(json)
        XCTAssertEqual(decoded.count, 2)
        XCTAssertEqual(decoded[0].center.x, 0.123, accuracy: 1e-9)
        XCTAssertEqual(decoded[1].relativeArea, 0.015, accuracy: 1e-9)
        XCTAssertTrue(ReferenceMatchService.decodeHoles("[]").isEmpty)
    }
}
