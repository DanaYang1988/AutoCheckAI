import Foundation
import XCTest
@testable import AutoCheckAI

/// 扫码功能测试：二维码内容解析（纯函数）与按零件文件夹保存。
final class QRCodeTests: XCTestCase {
    private let knownParts: [String: String] = [
        "T15-8400020": "T15",
        "T15-SILL-LH": "T15",
        "501003687AA": "T15" // 相似件也归属 T15 零件库
    ]

    // MARK: - 二维码解析

    @MainActor
    func testPlainPartIDMatches() {
        let result = QRCodeParser.parse("T15-8400020", knownParts: knownParts)
        XCTAssertEqual(result, .matched(modelCode: "T15", partID: "T15-8400020"))
    }

    @MainActor
    func testPlainPartIDWithWhitespaceTrimmed() {
        let result = QRCodeParser.parse("  T15-SILL-LH  ", knownParts: knownParts)
        XCTAssertEqual(result, .matched(modelCode: "T15", partID: "T15-SILL-LH"))
    }

    @MainActor
    func testUnknownPartIDRejected() {
        let result = QRCodeParser.parse("X-UNKNOWN-PART", knownParts: knownParts)
        XCTAssertEqual(result, .unknownPart("X-UNKNOWN-PART"))
    }

    @MainActor
    func testJSONFormatMatches() {
        let json = #"{"model":"T15","part_id":"T15-8400020"}"#
        let result = QRCodeParser.parse(json, knownParts: knownParts)
        XCTAssertEqual(result, .matched(modelCode: "T15", partID: "T15-8400020"))
    }

    @MainActor
    func testJSONWithoutModelFieldMatches() {
        let json = #"{"part_id":"T15-SILL-LH"}"#
        let result = QRCodeParser.parse(json, knownParts: knownParts)
        XCTAssertEqual(result, .matched(modelCode: "T15", partID: "T15-SILL-LH"))
    }

    @MainActor
    func testJSONMalformedRejected() {
        XCTAssertEqual(QRCodeParser.parse("{not json", knownParts: knownParts), .invalid("JSON 格式无效"))
        XCTAssertEqual(QRCodeParser.parse(#"{"foo":"bar"}"#, knownParts: knownParts), .invalid("JSON 格式无效"))
    }

    @MainActor
    func testJSONUnknownPartRejected() {
        let json = #"{"model":"T15","part_id":"X-NOPE"}"#
        XCTAssertEqual(QRCodeParser.parse(json, knownParts: knownParts), .unknownPart("X-NOPE"))
    }

    @MainActor
    func testJSONModelMismatchRejected() {
        let json = #"{"model":"BJ7","part_id":"T15-8400020"}"#
        XCTAssertEqual(QRCodeParser.parse(json, knownParts: knownParts), .modelMismatch(modelCode: "BJ7", partID: "T15-8400020"))
    }

    @MainActor
    func testEmptyContentRejected() {
        XCTAssertEqual(QRCodeParser.parse("   ", knownParts: knownParts), .invalid("空内容"))
    }

    // MARK: - 按零件固定文件夹保存（协议第 6 条）

    @MainActor
    func testFolderPathUsesPartID() {
        let dir = DetectionImageFolder.directory(forPartID: "T15-8400020", base: URL(fileURLWithPath: "/base"))
        XCTAssertTrue(dir.path.contains("DetectionImages"))
        XCTAssertTrue(dir.path.hasSuffix("T15-8400020"))
    }

    @MainActor
    func testSaveCopyWritesFileToPartFolder() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("qr-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }

        // 源文件
        let sourceDir = base.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        let source = sourceDir.appendingPathComponent("record.jpg")
        try Data([0x01, 0x02, 0x03]).write(to: source)

        let destination = try DetectionImageFolder.saveCopy(
            partID: "T15-8400020",
            imageID: "IMG-123",
            sourceURL: source,
            base: base
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertTrue(destination.path.contains("DetectionImages/T15-8400020"))
        XCTAssertEqual(try Data(contentsOf: destination), Data([0x01, 0x02, 0x03]))
        // 源文件保持原位（复制而非移动）
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }
}
