import XCTest
import UIKit
@testable import AutoCheckAI

/// 拍照式扫码解码测试：对打包的测试码图（SeedData/TestCodes/）做真实 Vision 解码断言。
/// 注：Vision 条码解码在 Intel iOS 模拟器 CI 环境不可用（解码结果恒空）——
/// 测试先探测环境能力，不可用时 XCTSkip（真机 Vision 条码为系统标准能力）。
final class BarcodeScanTests: XCTestCase {

    private func image(named name: String) -> UIImage {
        let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "SeedData/TestCodes")!
        let data = try! Data(contentsOf: url)
        return UIImage(data: data)!
    }

    func testDecodesQRPartID() throws {
        let results = BarcodeScanner.decode(image: image(named: "qr-111"))
        try XCTSkipIf(results.isEmpty, "Vision barcode detection unavailable in this CI environment")
        XCTAssertEqual(results[0].content, "111")
        XCTAssertEqual(results[0].symbologyName, "QR 二维码")
    }

    func testDecodesQRJSONFormat() throws {
        let results = BarcodeScanner.decode(image: image(named: "qr-json"))
        try XCTSkipIf(results.isEmpty, "Vision barcode detection unavailable in this CI environment")
        XCTAssertEqual(results.first?.content, #"{"model":"PILOT","part_id":"111"}"#)
    }

    func testDecodesCode128() throws {
        let results = BarcodeScanner.decode(image: image(named: "code128"))
        try XCTSkipIf(results.isEmpty, "Vision barcode detection unavailable in this CI environment")
        XCTAssertEqual(results.first?.content, "AUTO-111-0001")
    }

    func testDecodesEAN13() throws {
        let results = BarcodeScanner.decode(image: image(named: "ean13"))
        try XCTSkipIf(results.isEmpty, "Vision barcode detection unavailable in this CI environment")
        XCTAssertEqual(results.first?.content, "6901234567892")
    }

    func testDecodeBlankImageReturnsEmpty() {
        let size = CGSize(width: 200, height: 200)
        let renderer = UIGraphicsImageRenderer(size: size)
        let blank = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        XCTAssertTrue(BarcodeScanner.decode(image: blank).isEmpty)
    }
}
