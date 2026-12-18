import Foundation
import SwiftData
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

    // MARK: - ZIP（STORED + CRC32，纯 Swift）

    @MainActor
    func testZIPRoundTripPreservesEntries() throws {
        let entries = [
            MinimalZIPWriter.Entry(name: "images/IMG-1.jpg", data: Data([0x01, 0x02, 0x03, 0x04])),
            MinimalZIPWriter.Entry(name: "images/中文-零件.jpg", data: Data((0..<200).map { UInt8($0 % 256) }))
        ]
        let zipData = MinimalZIPWriter.archive(entries: entries)
        let read = try MinimalZIPReader.readEntries(from: zipData)
        XCTAssertEqual(read.count, 2)
        XCTAssertEqual(read[0].name, "images/IMG-1.jpg")
        XCTAssertEqual(read[0].data, entries[0].data)
        XCTAssertEqual(read[0].crc32, CRC32.checksum(entries[0].data))
        XCTAssertEqual(read[1].name, "images/中文-零件.jpg", "UTF-8 文件名必须正确还原")
        XCTAssertEqual(read[1].data, entries[1].data)
    }

    @MainActor
    func testZIPVerifyPassesForMatchingEntries() throws {
        let data1 = Data([0xAA, 0xBB])
        let entries = [MinimalZIPWriter.Entry(name: "a.bin", data: data1)]
        let zipData = MinimalZIPWriter.archive(entries: entries)
        let expected = [(name: "a.bin", sha256Hex: CollectionImageStore.sha256Hex(data1), size: data1.count)]
        XCTAssertTrue(MinimalZIPReader.verify(zipData, against: expected).isEmpty, "CRC32/大小/SHA-256 全匹配应通过")
    }

    @MainActor
    func testZIPCorruptedByteDetected() throws {
        let data1 = Data([0xAA, 0xBB, 0xCC])
        let zipData = MinimalZIPWriter.archive(entries: [MinimalZIPWriter.Entry(name: "a.bin", data: data1)])
        var corrupted = [UInt8](zipData)
        corrupted[40] ^= 0xFF // 翻转数据区一个字节
        let expected = [(name: "a.bin", sha256Hex: CollectionImageStore.sha256Hex(data1), size: data1.count)]
        let failures = MinimalZIPReader.verify(Data(corrupted), against: expected)
        XCTAssertFalse(failures.isEmpty, "损坏的 ZIP 内容必须被检出")
    }

    @MainActor
    func testZIPMissingEntryDetected() throws {
        let zipData = MinimalZIPWriter.archive(entries: [MinimalZIPWriter.Entry(name: "a.bin", data: Data([0x01]))])
        let expected = [
            (name: "a.bin", sha256Hex: CollectionImageStore.sha256Hex(Data([0x01])), size: 1),
            (name: "b.bin", sha256Hex: "", size: 0)
        ]
        let failures = MinimalZIPReader.verify(zipData, against: expected)
        XCTAssertTrue(failures.contains { $0.contains("缺失条目：b.bin") })
        XCTAssertTrue(failures.contains { $0.contains("条目数量不匹配") })
    }

    // MARK: - 完整性检查

    @MainActor
    private func makeTempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("export-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @MainActor
    private func makeManifest(entries: [DatasetManifest.ImageEntry], kind: DatasetManifest.Kind = .training) -> DatasetManifest {
        DatasetManifest(
            schemaVersion: DatasetManifest.currentSchemaVersion,
            datasetID: "DS-TEST",
            kind: kind,
            exportTimestamp: "2026-12-18T07:00:00Z",
            vehicleModel: "BJ7",
            totalImages: entries.count,
            passCount: entries.filter { $0.qualityRaw == "pass" }.count,
            failCount: entries.filter { $0.qualityRaw != "pass" }.count,
            entries: entries
        )
    }

    @MainActor
    private func makeEntry(
        imageID: String,
        data: Data,
        quality: String = "pass",
        source: String = "device",
        confirmed: Bool = false,
        duplicate: Bool = false
    ) -> DatasetManifest.ImageEntry {
        DatasetManifest.ImageEntry(
            imageID: imageID,
            sha256Hex: CollectionImageStore.sha256Hex(data),
            fileSizeBytes: data.count,
            relativePath: "images/\(imageID).jpg",
            sourceRaw: source,
            sourceConfirmed: confirmed,
            qualityRaw: quality,
            isDuplicate: duplicate
        )
    }

    @MainActor
    private func writeEntryFiles(_ entries: [DatasetManifest.ImageEntry], dataByID: [String: Data], to dir: URL) throws {
        let imagesDir = dir.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        for entry in entries {
            let data = dataByID[entry.imageID] ?? Data([0x00])
            try data.write(to: imagesDir.appendingPathComponent("\(entry.imageID).jpg"))
        }
    }

    @MainActor
    func testIntegrityCheckPassesForValidDirectory() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = Data([0x11, 0x22, 0x33])
        let entry = makeEntry(imageID: "IMG-1", data: data)
        let manifest = makeManifest(entries: [entry])
        try writeEntryFiles([entry], dataByID: ["IMG-1": data], to: dir)
        // CSV 行数一致
        let csvData = MetadataCSVBuilder.build(rows: [CollectionCSVRow(
            imageID: "IMG-1", partIDRaw: "P", physicalSampleID: "S", vehicleModelCode: "BJ7",
            viewAngle: "front", lightingCondition: "indoorLED", batchID: "B", capturedAt: Date(),
            imagePath: "images/IMG-1.jpg", qualityRaw: "pass", sharpnessScore: 100,
            sha256Hex: entry.sha256Hex, sourceRaw: "device", isDuplicate: false
        )])
        try csvData.write(to: dir.appendingPathComponent("metadata.csv"))

        let result = ExportIntegrityChecker.checkExportDirectory(at: dir, manifest: manifest)
        XCTAssertTrue(result.ok, "失败项：\(result.failures)")
    }

    @MainActor
    func testIntegrityDetectsMissingImage() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let entry = makeEntry(imageID: "IMG-MISSING", data: Data([0x01]))
        let manifest = makeManifest(entries: [entry])
        // 不写文件 → 缺失
        let result = ExportIntegrityChecker.checkExportDirectory(at: dir, manifest: manifest)
        XCTAssertFalse(result.ok)
        XCTAssertTrue(result.failures.contains { $0.contains("图片文件缺失") })
    }

    @MainActor
    func testIntegrityDetectsSHAMismatch() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let entry = makeEntry(imageID: "IMG-1", data: Data([0xAA, 0xAA]))
        let manifest = makeManifest(entries: [entry])
        // 写入不同内容 → SHA 不匹配
        try writeEntryFiles([entry], dataByID: ["IMG-1": Data([0xBB, 0xBB])], to: dir)
        let result = ExportIntegrityChecker.checkExportDirectory(at: dir, manifest: manifest)
        XCTAssertTrue(result.failures.contains { $0.contains("SHA-256 不匹配") })
    }

    @MainActor
    func testIntegrityDetectsDuplicateHashes() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let sameData = Data([0x42, 0x42])
        let e1 = makeEntry(imageID: "IMG-1", data: sameData)
        let e2 = makeEntry(imageID: "IMG-2", data: sameData)
        let manifest = makeManifest(entries: [e1, e2])
        try writeEntryFiles([e1, e2], dataByID: ["IMG-1": sameData, "IMG-2": sameData], to: dir)
        let result = ExportIntegrityChecker.checkExportDirectory(at: dir, manifest: manifest)
        XCTAssertTrue(result.failures.contains { $0.contains("重复图片") })
    }

    @MainActor
    func testIntegrityRejectsDemoSource() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = Data([0x01])
        let entry = makeEntry(imageID: "IMG-DEMO", data: data, source: "demo")
        let manifest = makeManifest(entries: [entry], kind: .full)
        try writeEntryFiles([entry], dataByID: ["IMG-DEMO": data], to: dir)
        let result = ExportIntegrityChecker.checkExportDirectory(at: dir, manifest: manifest)
        XCTAssertTrue(result.failures.contains { $0.contains("不可信来源") }, "Demo/未知来源必须在导出层被拒绝")
    }

    @MainActor
    func testIntegrityRejectsFailImageInTrainingSet() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = Data([0x01])
        let entry = makeEntry(imageID: "IMG-FAIL", data: data, quality: "fail:blur")
        let manifest = makeManifest(entries: [entry], kind: .training)
        try writeEntryFiles([entry], dataByID: ["IMG-FAIL": data], to: dir)
        let result = ExportIntegrityChecker.checkExportDirectory(at: dir, manifest: manifest)
        XCTAssertTrue(result.failures.contains { $0.contains("不合格图片") })
    }

    @MainActor
    func testIntegrityRejectsUnconfirmedImportInTrainingSet() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = Data([0x01])
        let entry = makeEntry(imageID: "IMG-IMP", data: data, source: "imported", confirmed: false)
        let manifest = makeManifest(entries: [entry], kind: .training)
        try writeEntryFiles([entry], dataByID: ["IMG-IMP": data], to: dir)
        let result = ExportIntegrityChecker.checkExportDirectory(at: dir, manifest: manifest)
        XCTAssertTrue(result.failures.contains { $0.contains("未确认的导入图片") })
    }

    @MainActor
    func testIntegrityDetectsCSVRowMismatch() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = Data([0x01])
        let entry = makeEntry(imageID: "IMG-1", data: data)
        let manifest = makeManifest(entries: [entry])
        try writeEntryFiles([entry], dataByID: ["IMG-1": data], to: dir)
        // CSV 只有表头（0 数据行）→ 行数不一致
        try MetadataCSVBuilder.build(rows: []).write(to: dir.appendingPathComponent("metadata.csv"))
        let result = ExportIntegrityChecker.checkExportDirectory(at: dir, manifest: manifest)
        XCTAssertTrue(result.failures.contains { $0.contains("CSV 行数") })
    }

    // MARK: - 导出编排（端到端 + 失败保护）

    @MainActor
    private func makeMemoryContainer() throws -> ModelContainer {
        // 注意：ModelContext 不保证强持有容器——容器被释放后 @Model 分配会触发运行时陷阱。
        // 测试必须持有容器本身（返回容器而非裸 context）。
        let schema = AppModelContainerFactory.schema
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    @MainActor
    private func saveTwoImages(context: ModelContext) throws -> [CaptureImageEntity] {
        context.insert(CaptureBatchEntity(batchID: "B-EXP", name: "e", vehicleModelCode: "BJ7"))
        try context.save()
        func input(data: Data, sample: String) -> CollectionCaptureSaver.Input {
            CollectionCaptureSaver.Input(
                imageData: data, partIDRaw: "BJ7-HINGE-L", physicalSampleID: sample,
                vehicleModelCode: "BJ7", batchID: "B-EXP", viewAngle: .front, lighting: .indoorLED,
                capturedAt: Date(), qualityRaw: "pass", sharpnessScore: 200,
                sourceRaw: "device", sourceConfirmed: false
            )
        }
        let first = try CollectionCaptureSaver.save(input(data: Data([0xDE, 0xAD]), sample: "S-1"), context: context)
        let second = try CollectionCaptureSaver.save(input(data: Data([0xBE, 0xEF]), sample: "S-2"), context: context)
        return [first, second]
    }

    @MainActor
    func testExporterEndToEndZIPMatchesManifestAndOriginalsUntouched() throws {
        let container = try makeMemoryContainer()
        let context = container.mainContext
        let images = try saveTwoImages(context: context)
        defer {
            for image in images {
                try? CollectionImageStore.shared.deleteFile(relativePath: image.imageRelativePath)
            }
        }
        let allEntities = try context.fetch(FetchDescriptor<CaptureImageEntity>())

        let output = try DatasetExporter.export(entities: allEntities, batchID: "B-EXP", partIDRaw: nil, mode: .training)
        defer { try? FileManager.default.removeItem(at: output.exportDirectory) }

        XCTAssertEqual(output.imageCount, 2)
        XCTAssertEqual(output.manifest.entries.count, 2)
        XCTAssertEqual(output.manifest.kind, .training)
        // ZIP 复核（导出器内部已复核；此处独立复验条目数量一致）
        let zipData = try Data(contentsOf: output.zipURL)
        let readEntries = try MinimalZIPReader.readEntries(from: zipData)
        XCTAssertEqual(readEntries.count, 2 + 2, "2 张图片 + metadata.csv + manifest.json")
        XCTAssertTrue(readEntries.contains { $0.name == "metadata.csv" })
        XCTAssertTrue(readEntries.contains { $0.name == "manifest.json" })
        // 原始照片未被移动/删除
        for image in images {
            XCTAssertTrue(CollectionImageStore.shared.verifyFile(
                relativePath: image.imageRelativePath, expectedSHA256: image.sha256Hex
            ).exists, "导出不得影响原始照片")
        }
    }

    @MainActor
    func testExporterFailureKeepsOriginalsAndCleansPartials() throws {
        let container = try makeMemoryContainer()
        let context = container.mainContext
        let images = try saveTwoImages(context: context)
        defer {
            for image in images {
                try? CollectionImageStore.shared.deleteFile(relativePath: image.imageRelativePath)
            }
        }
        // 删除第二张原始文件 → 导出必须中止
        try CollectionImageStore.shared.deleteFile(relativePath: images[1].imageRelativePath)
        let allEntities = try context.fetch(FetchDescriptor<CaptureImageEntity>())

        XCTAssertThrowsError(try DatasetExporter.export(
            entities: allEntities, batchID: "B-EXP", partIDRaw: nil, mode: .training
        )) { error in
            guard case DatasetExporter.ExportError.originalFileMissing = error else {
                return XCTFail("应为 originalFileMissing，实际 \(error)")
            }
        }
        // 第一张原始文件不受影响；导出目录无半成品残留
        XCTAssertTrue(CollectionImageStore.shared.verifyFile(
            relativePath: images[0].imageRelativePath, expectedSHA256: images[0].sha256Hex
        ).exists, "失败不得影响原始照片")
        let exportsBase = CollectionPaths.exportsDirectory(batchID: "B-EXP")
        let leftoverDirs = (try? FileManager.default.contentsOfDirectory(at: exportsBase, includingPropertiesForKeys: nil)) ?? []
        XCTAssertTrue(leftoverDirs.isEmpty, "失败的导出不得残留半成品目录")
    }
}
