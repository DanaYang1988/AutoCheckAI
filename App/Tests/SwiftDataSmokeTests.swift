import Foundation
import XCTest
import SwiftData
@testable import AutoCheckAI

/// App 层冒烟测试：SwiftData 内存容器的基本读写。
/// 注意：用 XCTest 而非 Swift Testing——后者在 Intel macOS runner 的模拟器上
/// 出现 runner bootstrap 崩溃（SIGILL），XCTest 的模拟器运行机制成熟稳定。
final class SwiftDataSmokeTests: XCTestCase {
    @MainActor
    func testInMemoryContainerInsertAndFetch() throws {
        let schema = Schema([VehicleModelEntity.self, PartEntity.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        context.insert(VehicleModelEntity(code: "T1", nameEn: "Test", nameZh: "测试"))
        try context.save()

        let fetched = try context.fetch(FetchDescriptor<VehicleModelEntity>())
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched.first?.code, "T1")
    }

    @MainActor
    func testManyToManyRelationshipLinksBothSides() throws {
        let schema = Schema([VehicleModelEntity.self, PartEntity.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let vehicle = VehicleModelEntity(code: "BJ7", nameEn: "Body", nameZh: "白车身")
        let part = PartEntity(partIDRaw: "BJ7-HINGE-L", nameEn: "Hinge L", nameZh: "左铰链", categoryRaw: "hinge", symbolName: "door.left.hand.closed")
        vehicle.parts.append(part)
        part.vehicleModels.append(vehicle)
        context.insert(vehicle)
        context.insert(part)
        try context.save()

        let fetchedVehicle = try context.fetch(FetchDescriptor<VehicleModelEntity>()).first
        XCTAssertEqual(fetchedVehicle?.parts.count, 1)
        XCTAssertEqual(fetchedVehicle?.parts.first?.partIDRaw, "BJ7-HINGE-L")
    }

    @MainActor
    func testRecordEntityStoresRawValues() throws {
        let schema = Schema([InspectionRecordEntity.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        let record = InspectionRecordEntity(
            inspectionID: UUID(),
            vehicleModelCode: "BJ7",
            verdictRaw: "ng",
            ruleSetVersion: "1.0.0",
            modelVersion: "demo-scripted-1.0.0",
            isDemo: true,
            imageRelativePath: "Inspections/test.jpg",
            resultJSON: Data("{}".utf8)
        )
        context.insert(record)
        try context.save()

        let fetched = try context.fetch(FetchDescriptor<InspectionRecordEntity>())
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched.first?.isDemo, true)
        XCTAssertEqual(fetched.first?.verdictRaw, "ng")
    }
}
