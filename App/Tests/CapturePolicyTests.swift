import Foundation
import XCTest
import AutoCheckCore
@testable import AutoCheckAI

/// 采集策略纯逻辑测试：分辨率门（CI 可跑，无需相机）。
final class CapturePolicyTests: XCTestCase {
    @MainActor
    func testResolutionGateAcceptsFullHD() {
        let buffer = GrayImageBuffer(width: 1920, height: 1080, fill: 0)
        XCTAssertTrue(CameraService.resolutionIsSufficient(pixels: buffer))
    }

    @MainActor
    func testResolutionGateAcceptsMinimumBoundary() {
        let buffer = GrayImageBuffer(width: 1280, height: 720, fill: 0)
        XCTAssertTrue(CameraService.resolutionIsSufficient(pixels: buffer))
    }

    @MainActor
    func testResolutionGateRejectsSmallImage() {
        let buffer = GrayImageBuffer(width: 640, height: 480, fill: 0)
        XCTAssertFalse(CameraService.resolutionIsSufficient(pixels: buffer))
    }

    @MainActor
    func testResolutionGateRejectsBelowMinimumEdge() {
        // 长边达标但短边不足 → 拒绝
        let buffer = GrayImageBuffer(width: 1280, height: 719, fill: 0)
        XCTAssertFalse(CameraService.resolutionIsSufficient(pixels: buffer))
    }
}
