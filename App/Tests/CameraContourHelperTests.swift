import AVFoundation
import Foundation
import XCTest
@testable import AutoCheckAI

/// 真机反馈修复的纯函数测试：
/// 1) 预览/拍摄方向映射（iPad 旋转视野不对）
/// 2) 轮廓子路径拆分（Vision 多段子路径连成乱线）
final class CameraContourHelperTests: XCTestCase {

    // MARK: - 方向映射

    func testDeviceOrientationMapping() {
        XCTAssertEqual(AVCaptureVideoOrientation(deviceOrientation: .portrait), .portrait)
        XCTAssertEqual(AVCaptureVideoOrientation(deviceOrientation: .portraitUpsideDown), .portraitUpsideDown)
        // landscape 交叉映射（两枚举的 landscapeLeft/Right 定义相反，Apple AVCam 同款）
        XCTAssertEqual(AVCaptureVideoOrientation(deviceOrientation: .landscapeLeft), .landscapeRight)
        XCTAssertEqual(AVCaptureVideoOrientation(deviceOrientation: .landscapeRight), .landscapeLeft)
        // faceUp/faceDown/unknown 不映射（调用方保持上次有效值）
        XCTAssertNil(AVCaptureVideoOrientation(deviceOrientation: .faceUp))
        XCTAssertNil(AVCaptureVideoOrientation(deviceOrientation: .faceDown))
        XCTAssertNil(AVCaptureVideoOrientation(deviceOrientation: .unknown))
    }

    func testInterfaceOrientationMapping() {
        XCTAssertEqual(AVCaptureVideoOrientation(interfaceOrientation: .portrait), .portrait)
        XCTAssertEqual(AVCaptureVideoOrientation(interfaceOrientation: .landscapeLeft), .landscapeRight)
        XCTAssertEqual(AVCaptureVideoOrientation(interfaceOrientation: .landscapeRight), .landscapeLeft)
        XCTAssertNil(AVCaptureVideoOrientation(interfaceOrientation: .unknown))
    }

    // MARK: - 子路径拆分

    /// 两条不相连的方形路径（moveTo 分隔）应拆成两条子路径，
    /// 而不是被当成一条连续折线（真机"轮廓乱码"的根源）。
    func testSubpathsSplitAtMoveTo() {
        let path = CGMutablePath()
        // 方形 1：(0.1, 0.1) 区域
        path.move(to: CGPoint(x: 0.1, y: 0.1))
        path.addLine(to: CGPoint(x: 0.3, y: 0.1))
        path.addLine(to: CGPoint(x: 0.3, y: 0.3))
        path.addLine(to: CGPoint(x: 0.1, y: 0.3))
        path.closeSubpath()
        // 方形 2：(0.7, 0.7) 区域
        path.move(to: CGPoint(x: 0.7, y: 0.7))
        path.addLine(to: CGPoint(x: 0.9, y: 0.7))
        path.addLine(to: CGPoint(x: 0.9, y: 0.9))
        path.closeSubpath()

        let subpaths = path.subpaths()
        XCTAssertEqual(subpaths.count, 2, "两条独立方形应拆成两条子路径")
        XCTAssertEqual(subpaths[0].count, 4)
        XCTAssertEqual(subpaths[1].count, 3)
        XCTAssertEqual(subpaths[0][0], CGPoint(x: 0.1, y: 0.1))
        XCTAssertEqual(subpaths[1][0], CGPoint(x: 0.7, y: 0.7))
    }

    func testSubpathsSinglePath() {
        let path = CGMutablePath()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: 1, y: 0))
        path.addLine(to: CGPoint(x: 1, y: 1))
        path.closeSubpath()

        let subpaths = path.subpaths()
        XCTAssertEqual(subpaths.count, 1)
        XCTAssertEqual(subpaths[0].count, 3)
    }

    /// 最长子路径选择：外轮廓（8 点）优先于孔洞碎片（3 点）
    func testLongestSubpathSelection() {
        let path = CGMutablePath()
        // 短碎片
        path.move(to: CGPoint(x: 0.05, y: 0.05))
        path.addLine(to: CGPoint(x: 0.06, y: 0.05))
        path.addLine(to: CGPoint(x: 0.06, y: 0.06))
        // 长外轮廓
        path.move(to: CGPoint(x: 0.2, y: 0.2))
        for i in 0..<8 {
            path.addLine(to: CGPoint(x: 0.2 + Double(i) * 0.05, y: 0.2 + (i % 2 == 0 ? 0 : 0.4)))
        }

        let subpaths = path.subpaths()
        XCTAssertEqual(subpaths.count, 2)
        let longest = subpaths.max { $0.count < $1.count } ?? []
        XCTAssertEqual(longest.count, 9, "最长子路径 = 1 个 moveTo + 8 个 lineTo")
    }
}
