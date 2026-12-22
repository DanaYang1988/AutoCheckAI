import XCTest
@testable import AutoCheckAI

/// NCC 模板区域匹配测试（真实照片杂乱背景下的定位鲁棒性）。
final class TemplateMatcherTests: XCTestCase {

    /// 64×64 检测图：噪声底 + 一块 16×16 图案（位置 offset）
    private func scene(offsetX: Int, offsetY: Int, patchValue: Float = 200) -> [Float] {
        let size = 64
        var grid = [Float](repeating: 0, count: size * size)
        // 噪声底
        var seed: UInt64 = 42
        for i in grid.indices {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            grid[i] = Float(seed % 60) + 20
        }
        for y in offsetY..<(offsetY + 16) {
            for x in offsetX..<(offsetX + 16) {
                grid[y * size + x] = patchValue
            }
        }
        return grid
    }

    func testLocatesPatchAtKnownPosition() {
        let image = scene(offsetX: 20, offsetY: 30)
        let template = scene(offsetX: 0, offsetY: 0)  // 纯图案作模板
        let match = TemplateMatcher.locate(
            template: template, templateWidth: 64, templateHeight: 64,
            in: image, imageWidth: 64, imageHeight: 64
        )
        XCTAssertNotNil(match)
        XCTAssertEqual(match!.score, 1.0, accuracy: 0.05, "相同图应几乎完美匹配")
    }

    func testFindsPatchInsideNoise() {
        // 模板 = 16×16 纯图案；检测图 = 噪声 + 图案在 (20,30)
        var template = [Float](repeating: 200, count: 16 * 16)
        // 加少量噪声让模板非退化
        for i in template.indices { template[i] += Float(i % 7) }
        let image = scene(offsetX: 20, offsetY: 30)
        let match = TemplateMatcher.locate(
            template: template, templateWidth: 16, templateHeight: 16,
            in: image, imageWidth: 64, imageHeight: 64
        )
        XCTAssertNotNil(match, "应能在噪声图中找到图案")
        XCTAssertEqual(match!.x, 20, "定位偏移应精确")
        XCTAssertEqual(match!.y, 30)
        XCTAssertGreaterThan(match!.score, 0.8, "匹配分数应高")
    }

    func testMismatchedTemplateScoresLow() {
        // 模板与图中图案完全不同（明暗反转）→ 分数低
        var template = [Float](repeating: 0, count: 16 * 16)
        for i in template.indices { template[i] = 200 - Float(i % 7) }  // 与场景无关
        let image = scene(offsetX: 20, offsetY: 30, patchValue: 30)     // 暗块
        let match = TemplateMatcher.locate(
            template: template, templateWidth: 16, templateHeight: 16,
            in: image, imageWidth: 64, imageHeight: 64
        )
        XCTAssertNotNil(match)
        XCTAssertLessThan(match!.score, 0.6, "不匹配图案应低分")
    }

    func testRejectsInvalidSizes() {
        XCTAssertNil(TemplateMatcher.locate(template: [1], templateWidth: 2, templateHeight: 2, in: [1, 2, 3, 4], imageWidth: 2, imageHeight: 2))
        XCTAssertNil(TemplateMatcher.locate(template: [1, 2, 3, 4], templateWidth: 2, templateHeight: 2, in: [1, 2], imageWidth: 2, imageHeight: 1))
    }
}
