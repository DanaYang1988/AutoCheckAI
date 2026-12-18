import Foundation
import XCTest
import SwiftData
import AutoCheckCore
@testable import AutoCheckAI

/// 采集数据模型与存储模块测试（阶段三 A 第一批）。
final class CollectionTests: XCTestCase {
    // MARK: - 领域校验（纯函数）

    @MainActor
    func testIdentifierValidationAcceptsValidFormats() throws {
        try CollectionValidator.validateIdentifier("BJ7-HINGE-L", fieldName: "part_id")
        try CollectionValidator.validateIdentifier("SAMPLE_001", fieldName: "physical_sample_id")
        try CollectionValidator.validateIdentifier("B-20261218-01", fieldName: "capture_batch")
    }

    @MainActor
    func testIdentifierValidationRejectsEmpty() {
        XCTAssertThrowsError(try CollectionValidator.validateIdentifier("  ", fieldName: "part_id")) { error in
            guard case CollectionValidationError.emptyField = error else {
                return XCTFail("应为 emptyField，实际 \(error)")
            }
        }
    }

    @MainActor
    func testIdentifierValidationRejectsIllegalCharacters() {
        XCTAssertThrowsError(try CollectionValidator.validateIdentifier("零件/1", fieldName: "part_id")) { error in
            guard case CollectionValidationError.invalidFormat = error else {
                return XCTFail("应为 invalidFormat，实际 \(error)")
            }
        }
    }

    @MainActor
    func testCaptureFieldsValidationRequiresAllFields() throws {
        try CollectionValidator.validateCaptureFields(
            partID: "BJ7-HINGE-L",
            physicalSampleID: "SAMPLE-001",
            vehicleModelCode: "BJ7",
            viewAngle: .front,
            lighting: .indoorLED
        )
        XCTAssertThrowsError(try CollectionValidator.validateCaptureFields(
            partID: "", physicalSampleID: "SAMPLE-001", vehicleModelCode: "BJ7",
            viewAngle: .front, lighting: .indoorLED
        ))
    }

    // MARK: - 质量映射与 Demo 隔离（门槛不降低）

    @MainActor
    func testQualityMappingPass() {
        let decision = QualityDecision(
            verdict: .pass,
            failedMetrics: [],
            metrics: ImageQualityMetrics(laplacianVariance: 200, meanBrightness: 120, clippedPixelRatio: 0)
        )
        XCTAssertEqual(CollectionQualityMapper.qualityRaw(decision: decision, resolutionOK: true), "pass")
    }

    @MainActor
    func testQualityMappingFailWithReasons() {
        let decision = QualityDecision(
            verdict: .fail,
            failedMetrics: [.blur, .tooDark],
            metrics: ImageQualityMetrics(laplacianVariance: 10, meanBrightness: 20, clippedPixelRatio: 0)
        )
        XCTAssertEqual(CollectionQualityMapper.qualityRaw(decision: decision, resolutionOK: true), "fail:blur,tooDark")
    }

    @MainActor
    func testQualityMappingResolutionFailure() {
        let decision = QualityDecision(
            verdict: .pass,
            failedMetrics: [],
            metrics: ImageQualityMetrics(laplacianVariance: 200, meanBrightness: 120, clippedPixelRatio: 0)
        )
        XCTAssertEqual(CollectionQualityMapper.qualityRaw(decision: decision, resolutionOK: false), "fail:resolution")
    }

    @MainActor
    func testExportableRequiresAllThreeConditions() {
        // 质量达标 + device 来源 + 非重复 → 可导出
        XCTAssertTrue(CollectionQualityMapper.isExportable(qualityRaw: "pass", source: .device, isDuplicate: false))
        // 三个条件任一不满足 → 不可导出（Demo/导入/模糊/重复一律拒绝）
        XCTAssertFalse(CollectionQualityMapper.isExportable(qualityRaw: "fail:blur", source: .device, isDuplicate: false))
        XCTAssertFalse(CollectionQualityMapper.isExportable(qualityRaw: "pass", source: .imported, isDuplicate: false))
        XCTAssertFalse(CollectionQualityMapper.isExportable(qualityRaw: "pass", source: .device, isDuplicate: true))
    }

    // MARK: - SHA-256（已知向量）

    @MainActor
    func testSHA256KnownVector() {
        // "abc" 的标准 SHA-256
        let data = Data("abc".utf8)
        XCTAssertEqual(
            CollectionImageStore.sha256Hex(data),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    // MARK: - SwiftData 实体

    @MainActor
    private func makeInMemoryContainer() throws -> ModelContainer {
        let schema = AppModelContainerFactory.schema
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    @MainActor
    func testCaptureEntitiesInsertAndQuery() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext

        let batch = CaptureBatchEntity(batchID: "B-20261218-01", name: "批次1", vehicleModelCode: "BJ7")
        context.insert(batch)
        let image = CaptureImageEntity(
            imageID: "IMG-0001",
            partIDRaw: "BJ7-HINGE-L",
            physicalSampleID: "SAMPLE-001",
            vehicleModelCode: "BJ7",
            viewAngleRaw: CaptureViewAngle.front.rawValue,
            lightingConditionRaw: CaptureLightingCondition.indoorLED.rawValue,
            batchID: batch.batchID,
            capturedAt: Date(timeIntervalSince1970: 1_700_000_000),
            imageRelativePath: "CaptureImages/test.jpg",
            qualityRaw: "pass",
            sharpnessScore: 200,
            sha256Hex: "a".repeated(64),
            sourceRaw: CaptureSource.device.rawValue,
            isExportable: true
        )
        image.batch = batch
        batch.images.append(image)
        context.insert(image)
        try context.save()

        let fetchedImages = try context.fetch(FetchDescriptor<CaptureImageEntity>())
        XCTAssertEqual(fetchedImages.count, 1)
        XCTAssertEqual(fetchedImages.first?.partIDRaw, "BJ7-HINGE-L")
        XCTAssertEqual(fetchedImages.first?.sourceRaw, "device")
        // 批次关联
        let fetchedBatch = try context.fetch(FetchDescriptor<CaptureBatchEntity>()).first
        XCTAssertEqual(fetchedBatch?.images.count, 1)
    }

    @MainActor
    func testBatchCascadeDeletesImages() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext

        let batch = CaptureBatchEntity(batchID: "B-1", name: "b", vehicleModelCode: "BJ7")
        context.insert(batch)
        let image = CaptureImageEntity(
            imageID: "IMG-1", partIDRaw: "P", physicalSampleID: "S", vehicleModelCode: "BJ7",
            viewAngleRaw: "front", lightingConditionRaw: "indoorLED", batchID: "B-1",
            capturedAt: Date(), imageRelativePath: "CaptureImages/x.jpg", qualityRaw: "pass",
            sharpnessScore: 100, sha256Hex: "b".repeated(64), sourceRaw: "device", isExportable: true
        )
        image.batch = batch
        batch.images.append(image)
        context.insert(image)
        try context.save()

        context.delete(batch)
        try context.save()

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<CaptureImageEntity>()), 0, "级联删除：批次删除后图片实体一并删除")
    }

    @MainActor
    func testUniqueGuardRejectsDuplicateImageID() throws {
        // SwiftData @Attribute(.unique) 本地保存不强制唯一——应用层守卫必须拦截
        let container = try makeInMemoryContainer()
        let context = container.mainContext

        func makeImage(id: String) -> CaptureImageEntity {
            CaptureImageEntity(
                imageID: id, partIDRaw: "P", physicalSampleID: "S", vehicleModelCode: "BJ7",
                viewAngleRaw: "front", lightingConditionRaw: "indoorLED", batchID: "B-1",
                capturedAt: Date(), imageRelativePath: "CaptureImages/\(id).jpg", qualityRaw: "pass",
                sharpnessScore: 100, sha256Hex: "c".repeated(64), sourceRaw: "device", isExportable: true
            )
        }
        context.insert(makeImage(id: "IMG-DUP"))
        try context.save()
        // 第二个同 ID 被守卫拒绝
        XCTAssertThrowsError(try CollectionUniqueGuard.ensureImageIDAvailable("IMG-DUP", context: context)) { error in
            guard case CollectionValidationError.duplicateID(let field, _) = error else {
                return XCTFail("应为 duplicateID，实际 \(error)")
            }
            XCTAssertEqual(field, "image_id")
        }
    }

    @MainActor
    func testUniqueGuardRejectsDuplicateSampleAndBatch() throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        context.insert(PhysicalSampleEntity(sampleID: "SAMPLE-1", partIDRaw: "P", vehicleModelCode: "BJ7"))
        context.insert(CaptureBatchEntity(batchID: "B-1", name: "b", vehicleModelCode: "BJ7"))
        try context.save()

        XCTAssertThrowsError(try CollectionUniqueGuard.ensureSampleIDAvailable("SAMPLE-1", context: context))
        XCTAssertThrowsError(try CollectionUniqueGuard.ensureBatchIDAvailable("B-1", context: context))
        // 新 ID 通过
        try CollectionUniqueGuard.ensureSampleIDAvailable("SAMPLE-2", context: context)
        try CollectionUniqueGuard.ensureBatchIDAvailable("B-2", context: context)
    }

    // MARK: - 存储：不覆盖保护 + 哈希校验

    @MainActor
    func testStoreSaveReturnsPathAndHash() throws {
        let store = CollectionImageStore.shared
        let data = Data([0x01, 0x02, 0x03])
        let (path, hash) = try store.saveImage(data, fileName: "unit-test-1.jpg")
        XCTAssertTrue(path.hasPrefix("CaptureImages/"))
        XCTAssertEqual(hash, CollectionImageStore.sha256Hex(data))

        let verification = store.verifyFile(relativePath: path, expectedSHA256: hash)
        XCTAssertTrue(verification.exists)
        XCTAssertEqual(verification.size, 3)
        XCTAssertTrue(verification.hashMatches)

        try store.deleteFile(relativePath: path)
        XCTAssertFalse(store.verifyFile(relativePath: path, expectedSHA256: hash).exists)
    }

    @MainActor
    func testStoreNeverOverwritesExistingFile() throws {
        let store = CollectionImageStore.shared
        let first = try store.saveImage(Data([0xAA]), fileName: "unit-test-overwrite.jpg")
        // 同名再次保存必须抛错，绝不以新盖旧
        XCTAssertThrowsError(try store.saveImage(Data([0xBB]), fileName: "unit-test-overwrite.jpg")) { error in
            guard case CollectionStoreError.fileAlreadyExists = error else {
                return XCTFail("应为 fileAlreadyExists，实际 \(error)")
            }
        }
        // 原文件内容未被覆盖
        let verification = store.verifyFile(relativePath: first.relativePath, expectedSHA256: first.sha256Hex)
        XCTAssertTrue(verification.hashMatches, "原文件必须保持原样")
        try store.deleteFile(relativePath: first.relativePath)
    }

    @MainActor
    func testStoreHashMismatchDetected() throws {
        let store = CollectionImageStore.shared
        let (path, hash) = try store.saveImage(Data([0x01]), fileName: "unit-test-mismatch.jpg")
        let verification = store.verifyFile(relativePath: path, expectedSHA256: CollectionImageStore.sha256Hex(Data([0x02])))
        XCTAssertTrue(verification.exists)
        XCTAssertFalse(verification.hashMatches, "哈希不匹配必须被发现（导出完整性检查依据）")
        try store.deleteFile(relativePath: path)
    }
}

private extension String {
    func repeated(_ count: Int) -> String {
        String(repeating: self, count: count)
    }
}
