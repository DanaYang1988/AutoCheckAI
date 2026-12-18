import Foundation
import XCTest
import UIKit
import AutoCheckCore
@testable import AutoCheckAI

/// vImage 实现 ↔ Core 朴素参考实现（Windows 已验证数学正确性）的金值对照。
/// 只在 macOS CI / Mac 上运行（vImage 为 Apple 平台框架）。
///
/// 注意（对应 Docs/device-verification-checklist.md #1）：
/// vImage Planar8 卷积输出饱和钳制且包含边界填充，平坦图的拉普拉斯方差不为 0
/// （边界伪值贡献），因此对照测试只验证"阶"：平坦图两者都小、棋盘图两者都大，
/// 亮度均值与截断占比（不涉及卷积）应精确一致。
/// 用 XCTest（Swift Testing 在 Intel runner 模拟器上有 bootstrap 崩溃，见 SwiftDataSmokeTests）。
final class VImageCrossCheckTests: XCTestCase {
    /// 构造 64x64 合成灰度缓冲（平坦或棋盘）
    private func syntheticBuffer(width: Int = 64, height: Int = 64, checker: Bool, fill: UInt8 = 128) -> GrayImageBuffer {
        var data = [UInt8](repeating: fill, count: width * height)
        if checker {
            for y in 0..<height {
                for x in 0..<width {
                    data[y * width + x] = (x + y) % 2 == 0 ? 0 : 255
                }
            }
        }
        return GrayImageBuffer(width: width, height: height, data: data)
    }

    @MainActor
    func testFlatImageVarianceIsSmallInBothImplementations() {
        let buffer = syntheticBuffer(checker: false)
        let vImage = VImageQualityMetrics().computeMetrics(pixels: buffer, in: nil)
        let naive = NaiveImageMetrics().computeMetrics(pixels: buffer, in: nil)
        XCTAssertEqual(naive.laplacianVariance, 0)
        // vImage 有边界伪值，但远小于清晰图（棋盘图 > 100_000）
        XCTAssertLessThan(vImage.laplacianVariance, 5_000)
    }

    @MainActor
    func testCheckerboardVarianceIsLargeInBothImplementations() {
        let buffer = syntheticBuffer(checker: true)
        let vImage = VImageQualityMetrics().computeMetrics(pixels: buffer, in: nil)
        let naive = NaiveImageMetrics().computeMetrics(pixels: buffer, in: nil)
        XCTAssertGreaterThan(naive.laplacianVariance, 10_000)
        // vImage Planar8 输出饱和钳制（±1020 → 0/255），方差 ≈ 255²/2 ≈ 3.2 万，
        // 显著高于平坦图的 <5000，阈值取 10_000 区分两阶即可
        XCTAssertGreaterThan(vImage.laplacianVariance, 10_000)
    }

    @MainActor
    func testBrightnessAndClippedRatioMatchExactly() {
        let buffer = syntheticBuffer(checker: false, fill: 200)
        let vImage = VImageQualityMetrics().computeMetrics(pixels: buffer, in: nil)
        let naive = NaiveImageMetrics().computeMetrics(pixels: buffer, in: nil)
        XCTAssertEqual(vImage.meanBrightness, naive.meanBrightness, accuracy: 1e-9)
        XCTAssertEqual(vImage.clippedPixelRatio, naive.clippedPixelRatio)
        XCTAssertEqual(vImage.meanBrightness, 200)
    }

    @MainActor
    func testRoiMappingMatchesNaiveImplementation() {
        // 左半平坦、右半棋盘，ROI 取右半：两者方差都应显著
        var data = [UInt8](repeating: 128, count: 64 * 64)
        for y in 0..<64 {
            for x in 32..<64 {
                data[y * 64 + x] = (x + y) % 2 == 0 ? 0 : 255
            }
        }
        let buffer = GrayImageBuffer(width: 64, height: 64, data: data)
        let roi = BoundingBox(x: 0.5, y: 0, width: 0.5, height: 1)
        let vImage = VImageQualityMetrics().computeMetrics(pixels: buffer, in: roi)
        let naive = NaiveImageMetrics().computeMetrics(pixels: buffer, in: roi)
        XCTAssertGreaterThan(naive.laplacianVariance, 10_000)
        // 同 checkerboard 用例：Planar8 钳制后方差 ≈ 3 万级
        XCTAssertGreaterThan(vImage.laplacianVariance, 10_000)
    }
}
