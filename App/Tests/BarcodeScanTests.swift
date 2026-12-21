import XCTest
import UIKit
@testable import AutoCheckAI

/// 拍照式扫码解码测试：对打包的测试码图（SeedData/TestCodes/）做真实 Vision 解码断言。
/// 在 macOS CI 上运行——解码链路不再依赖真机才可验证。
final class BarcodeScanTests: XCTestCase {

    private func image(named name: String) -> UIImage {
        let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "SeedData/TestCodes")!
        let data = try! Data(contentsOf: url)
        return UIImage(data: data)!
    }

    func testDecodesQRPartID() {
        let results = BarcodeScanner.decode(image: image(named: "qr-111"))
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].content, "111")
        XCTAssertEqual(results[0].symbologyName, "QR 二维码")
    }

    func testDecodesQRJSONFormat() {
        let results = BarcodeScanner.decode(image: image(named: "qr-json"))
        XCTAssertEqual(results.first?.content, #"{"model":"PILOT","part_id":"111"}"#)
    }

    func testDecodesCode128() {
        let results = BarcodeScanner.decode(image: image(named: "code128"))
        XCTAssertEqual(results.first?.content, "AUTO-111-0001")
        XCTAssertEqual(results.first?.symbologyName, "Code128")
    }

    func testDecodesEAN13() {
        let results = BarcodeScanner.decode(image: image(named: "ean13"))
        XCTAssertEqual(results.first?.content, "6901234567892")
        XCTAssertEqual(results.first?.symbologyName, "EAN-13")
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
