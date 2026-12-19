import Foundation
import XCTest
import SwiftData
@testable import AutoCheckAI

/// 容器工厂双模式验证：磁盘模式与内存降级模式（同一 Schema、全部 6 实体可用、种子导入正常）。
/// 注意：不能仅凭"App 不再 Early unexpected exit"判定修复完成——必须确认实体读写正常。
final class SwiftDataFallbackTests: XCTestCase {
    /// 全部 6 个实体插入并读取（任一实体不支持即失败）
    @MainActor
    private func insertAndVerifyAllEntities(in context: ModelContext) throws {
        context.insert(UserEntity(username: "u1", displayName: "测试", roleRaw: "operator"))
        let vehicle = VehicleModelEntity(code: "V1", nameEn: "V", nameZh: "车", categoryRaw: "body")
        let part = PartEntity(partIDRaw: "V1-P", nameEn: "P", nameZh: "件", categoryRaw: "hinge", symbolName: "sensor")
        vehicle.parts.append(part)
        part.vehicleModels.append(vehicle)
        context.insert(vehicle)
        context.insert(part)
        context.insert(RuleSetEntity(identifier: "V1@1.0.0", vehicleModelCode: "V1", version: "1.0.0", payloadJSON: Data("{}".utf8), isActive: true))
        context.insert(MLModelInfoEntity(name: "m", version: "1", isDemo: true))
        context.insert(InspectionRecordEntity(
            inspectionID: UUID(), vehicleModelCode: "V1", verdictRaw: "ok",
            ruleSetVersion: "1.0.0", modelVersion: "demo-scripted-1.0.0", isDemo: true,
            imageRelativePath: "Inspections/t.jpg", resultJSON: Data("{}".utf8)))
        try context.save()

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<UserEntity>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<VehicleModelEntity>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PartEntity>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<RuleSetEntity>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MLModelInfoEntity>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<InspectionRecordEntity>()), 1)
    }

    /// 磁盘模式：可写临时目录 → 持久存储，全部实体读写正常
    @MainActor
    func testDiskModeIsPersistentAndSupportsAllEntities() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("autocheck-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let result = AppModelContainerFactory.make(diskURL: tempURL)
        XCTAssertTrue(result.isPersistent, "可写磁盘路径应走持久模式")
        try insertAndVerifyAllEntities(in: result.container.mainContext)
    }

    /// 降级模式：不可写路径（系统根目录）→ 内存容器，全部实体读写正常
    @MainActor
    func testFallbackModeUsesInMemoryWhenDiskFails() throws {
        let result = AppModelContainerFactory.make(diskURL: URL(fileURLWithPath: "/autocheck-unwritable-test"))
        XCTAssertFalse(result.isPersistent, "磁盘初始化失败应降级为内存模式")
        try insertAndVerifyAllEntities(in: result.container.mainContext)
    }

    /// 降级模式下种子数据导入正常（与磁盘模式走完全相同的导入路径）
    @MainActor
    func testSeedImportWorksInFallbackMode() throws {
        let result = AppModelContainerFactory.make(diskURL: URL(fileURLWithPath: "/autocheck-unwritable-test"))
        XCTAssertFalse(result.isPersistent)

        let context = result.container.mainContext
        try SeedDataImporter.importIfNeeded(context: context)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<VehicleModelEntity>()), 4, "BJ7 + T7 + T15 + PILOT")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PartEntity>()), 24)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<RuleSetEntity>()), 4, "bj7 + t7 + t15 + pilot 规则集")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MLModelInfoEntity>()), 3, "演示模型 + 检测/分类试点模型")

        // 幂等：二次导入不重复
        try SeedDataImporter.importIfNeeded(context: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<VehicleModelEntity>()), 4)
    }

    /// 种子导入在磁盘模式下同样通过（对照）
    @MainActor
    func testSeedImportWorksInDiskMode() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("autocheck-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let result = AppModelContainerFactory.make(diskURL: tempURL)
        XCTAssertTrue(result.isPersistent)
        let context = result.container.mainContext
        try SeedDataImporter.importIfNeeded(context: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<VehicleModelEntity>()), 4)
    }
}
