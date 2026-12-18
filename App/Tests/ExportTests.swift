import Foundation
import XCTest
@testable import AutoCheckAI

/// 导出模块测试：CSV（第二批第一阶段）/Manifest/完整性/ZIP/导出编排（后续批次补齐）。
final class ExportTests: XCTestCase {
    private func makeRow(
        imageID: String = "IMG-1",
        partID: String = "BJ7-HINGE-L",
        sampleID: String = "SAMPLE-001",
        noteField: String = "BJ7-HINGE-L",
        capturedAt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> CollectionCSVRow {
        CollectionCSVRow(
            imageID: imageID,
            partIDRaw: partID,
            physicalSampleID: sampleID,
            vehicleModelCode: noteField,
            viewAngle: "front",
            lightingCondition: "indoorLED",
            batchID: "B-1",
            capturedAt: capturedAt,
            imagePath: "CaptureImages/\(imageID).jpg",
            qualityRaw: "pass",
            sharpnessScore: 200,
            sha256Hex: String(repeating: "a", count: 64),
            sourceRaw: "device",
            isDuplicate: false
        )
    }

    // MARK: - CSV：10 必需字段精确匹配

    @MainActor
    func testCSVHeaderMatchesRequiredColumnsExactly() {
        let data = MetadataCSVBuilder.build(rows: [makeRow()])
        let rows = MetadataCSVBuilder.parseRows(from: data)
        XCTAssertEqual(rows.count, 2, "表头 + 1 数据行")
        XCTAssertEqual(rows[0], MetadataCSVBuilder.requiredColumns + MetadataCSVBuilder.extendedColumns)
        // 必需字段顺序与规范完全一致
        XCTAssertEqual(Array(rows[0].prefix(10)), MetadataCSVBuilder.requiredColumns)
        XCTAssertEqual(rows[0][0], "image_id")
        XCTAssertEqual(rows[0][9], "image_quality_status")
    }

    @MainActor
    func testCSVHasUTF8BOM() {
        let data = MetadataCSVBuilder.build(rows: [])
        let bytes = [UInt8](data)
        XCTAssertEqual(Array(bytes.prefix(3)), [0xEF, 0xBB, 0xBF], "UTF-8 BOM 必须存在（Excel 中文兼容）")
    }

    @MainActor
    func testCSVRowCountMatchesImageCount() {
        let rows = [makeRow(imageID: "IMG-1"), makeRow(imageID: "IMG-2"), makeRow(imageID: "IMG-3")]
        let data = MetadataCSVBuilder.build(rows: rows)
        XCTAssertEqual(MetadataCSVBuilder.dataRowCount(from: data), 3, "CSV 数据行数必须与图片数量一致")
    }

    // MARK: - CSV：中文与特殊字符转义

    @MainActor
    func testCSVChineseAndSpecialCharactersEscaped() {
        let data = MetadataCSVBuilder.build(rows: [makeRow(imageID: "IMG-中文,带逗号\"引号\n换行")])
        let rows = MetadataCSVBuilder.parseRows(from: data)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[1][0], "IMG-中文,带逗号\"引号\n换行", "引号内逗号/引号/换行必须正确还原")
    }

    @MainActor
    func testCSVEscapeFunction() {
        XCTAssertEqual(MetadataCSVBuilder.escape("plain"), "plain")
        XCTAssertEqual(MetadataCSVBuilder.escape("a,b"), "\"a,b\"")
        XCTAssertEqual(MetadataCSVBuilder.escape("a\"b"), "\"a\"\"b\"")
        XCTAssertEqual(MetadataCSVBuilder.escape("a\nb"), "\"a\nb\"")
    }

    // MARK: - Manifest：序列化往返与计数一致性

    @MainActor
    func testManifestRoundTripsExactly() throws {
        let manifest = DatasetManifest(
            schemaVersion: DatasetManifest.currentSchemaVersion,
            datasetID: "DS-B-1-20261218",
            kind: .training,
            exportTimestamp: "2026-12-18T07:00:00Z",
            vehicleModel: "BJ7",
            totalImages: 2,
            passCount: 2,
            failCount: 0,
            entries: [
                DatasetManifest.ImageEntry(
                    imageID: "IMG-1", sha256Hex: String(repeating: "a", count: 64), fileSizeBytes: 100,
                    relativePath: "images/IMG-1.jpg", sourceRaw: "device",
                    sourceConfirmed: false, qualityRaw: "pass", isDuplicate: false
                ),
                DatasetManifest.ImageEntry(
                    imageID: "IMG-2", sha256Hex: String(repeating: "b", count: 64), fileSizeBytes: 200,
                    relativePath: "images/IMG-2.jpg", sourceRaw: "imported",
                    sourceConfirmed: true, qualityRaw: "pass", isDuplicate: false
                )
            ]
        )
        let decoded = try DatasetManifest.decode(DatasetManifest.encode(manifest))
        XCTAssertEqual(decoded, manifest)
        XCTAssertEqual(decoded.schemaVersion, DatasetManifest.currentSchemaVersion)
        XCTAssertTrue(decoded.countsConsistent)
        XCTAssertEqual(decoded.entries[1].sourceRaw, "imported", "来源记录必须保留")
    }

    @MainActor
    func testManifestDetectsInconsistentCounts() throws {
        var manifest = DatasetManifest(
            schemaVersion: 1, datasetID: "DS-X", kind: .full,
            exportTimestamp: "2026-12-18T07:00:00Z", vehicleModel: "BJ7",
            totalImages: 5, passCount: 1, failCount: 0, entries: []
        )
        XCTAssertFalse(manifest.countsConsistent)
        // 全字段清零后才一致
        manifest.totalImages = 0
        manifest.passCount = 0
        manifest.failCount = 0
        XCTAssertTrue(manifest.countsConsistent)
    }
}
