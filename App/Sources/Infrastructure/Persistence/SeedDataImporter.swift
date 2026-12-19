import Foundation
import SwiftData
import AutoCheckCore

/// 种子数据导入：首次启动从 Bundle 资源导入车型/零件/规则集/模型登记。
/// 幂等：已有车型数据时直接跳过（重复启动不重复导入）。
enum SeedDataImporter {
    enum SeedImportError: Error {
        case missingSeedData(String)
    }

    // MARK: - 种子 JSON 结构（App 层定义；规则集 JSON 由 Core 的 AssemblyRuleSet 解码）

    private struct VehiclesFile: Codable {
        struct PartSeed: Codable {
            var partID: String
            var nameEn: String
            var nameZh: String
            var category: String
            var symbol: String
        }

        struct VehicleSeed: Codable {
            var code: String
            var nameEn: String
            var nameZh: String
            /// body（白车身）/ assembly（总装）
            var category: String
            var isActive: Bool
            var parts: [PartSeed]
        }

        var vehicles: [VehicleSeed]
    }

    static func importIfNeeded(context: ModelContext) throws {
        let existingVehicles = try context.fetchCount(FetchDescriptor<VehicleModelEntity>())
        guard existingVehicles == 0 else { return }

        // 1) 车型与零件
        guard let vehiclesURL = Bundle.main.url(forResource: "vehicles", withExtension: "json", subdirectory: "SeedData") else {
            throw SeedImportError.missingSeedData("缺少 SeedData/vehicles.json")
        }
        let vehiclesFile = try JSONDecoder().decode(VehiclesFile.self, from: Data(contentsOf: vehiclesURL))

        var partEntitiesByID: [String: PartEntity] = [:]
        for vehicle in vehiclesFile.vehicles {
            let vehicleEntity = VehicleModelEntity(
                code: vehicle.code,
                nameEn: vehicle.nameEn,
                nameZh: vehicle.nameZh,
                categoryRaw: vehicle.category,
                isActive: vehicle.isActive
            )
            for part in vehicle.parts {
                let partEntity: PartEntity
                if let existing = partEntitiesByID[part.partID] {
                    partEntity = existing
                } else {
                    partEntity = PartEntity(partIDRaw: part.partID, nameEn: part.nameEn, nameZh: part.nameZh, categoryRaw: part.category, symbolName: part.symbol)
                    partEntitiesByID[part.partID] = partEntity
                    context.insert(partEntity)
                }
                partEntity.vehicleModels.append(vehicleEntity)
                vehicleEntity.parts.append(partEntity)
            }
            context.insert(vehicleEntity)
        }

        // 2) 规则集（Core 解码 + 校验；引用零件必须存在于种子零件清单）
        guard let ruleSetURLs = Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: "SeedData/rulesets") else {
            throw SeedImportError.missingSeedData("缺少 SeedData/rulesets/")
        }
        let knownPartIDs = Set(partEntitiesByID.keys)
        for url in ruleSetURLs {
            let ruleSet = try JSONDecoder().decode(AssemblyRuleSet.self, from: Data(contentsOf: url))
            try RuleSetValidator.validate(ruleSet)
            // 数据一致性：规则集引用的零件（含相似件）必须出现在零件清单中
            for expectation in ruleSet.expectations {
                let referenced = [expectation.partID.rawValue] + expectation.similarPartIDs.map(\.rawValue)
                for partID in referenced where !knownPartIDs.contains(partID) {
                    throw RuleSetValidationError("规则集 \(url.lastPathComponent) 引用了未知零件 \(partID)")
                }
            }
            let payload = try JSONEncoder().encode(ruleSet)
            let entity = RuleSetEntity(
                identifier: "\(ruleSet.vehicleModelCode)@\(ruleSet.version)",
                vehicleModelCode: ruleSet.vehicleModelCode,
                version: ruleSet.version,
                payloadJSON: payload,
                isActive: true
            )
            context.insert(entity)
        }

        // 3) 模型版本登记：演示模型 + 试点模型（检测器 + 相似件细分类器）
        context.insert(MLModelInfoEntity(
            name: "demo-scripted",
            version: "1.0.0",
            inputWidth: 640,
            inputHeight: 640,
            supportedVehicleCodes: vehiclesFile.vehicles.map(\.code),
            installedAt: Date(),
            isDemo: true
        ))
        context.insert(MLModelInfoEntity(
            name: "part-detector",
            version: "0.1.0-pilot",
            bundleFileName: "part-detector.mlmodelc",
            inputWidth: 640,
            inputHeight: 640,
            supportedVehicleCodes: ["PILOT"],
            installedAt: Date(),
            isDemo: false
        ))
        context.insert(MLModelInfoEntity(
            name: "part-classifier",
            version: "0.1.0-pilot",
            bundleFileName: "part-classifier.mlmodelc",
            inputWidth: 224,
            inputHeight: 224,
            supportedVehicleCodes: ["PILOT"],
            installedAt: Date(),
            isDemo: false
        ))

        try context.save()
    }
}
