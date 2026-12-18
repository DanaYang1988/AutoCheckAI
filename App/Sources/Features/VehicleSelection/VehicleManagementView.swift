import SwiftUI
import SwiftData

/// 车型管理页：白车身/总装分组列表 + 零件数与规则集版本信息。
struct VehicleManagementView: View {
    @Query(sort: \VehicleModelEntity.code) private var vehicles: [VehicleModelEntity]
    @Query private var ruleSets: [RuleSetEntity]

    private var bodyVehicles: [VehicleModelEntity] { vehicles.filter { $0.categoryRaw == "body" } }
    private var assemblyVehicles: [VehicleModelEntity] { vehicles.filter { $0.categoryRaw == "assembly" } }

    var body: some View {
        List {
            Section("vehicle.category.body") {
                vehicleRows(bodyVehicles)
            }
            Section("vehicle.category.assembly") {
                vehicleRows(assemblyVehicles)
            }
        }
        .themeBackground()
        .navigationTitle("dashboard.vehicleManagement")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func vehicleRows(_ list: [VehicleModelEntity]) -> some View {
        if list.isEmpty {
            Text("vehicle.none")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            ForEach(list) { vehicle in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "car.side.fill")
                            .foregroundStyle(AppTheme.primary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(vehicle.code).font(.headline).foregroundStyle(AppTheme.primaryDark)
                            Text(vehicle.nameZh).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("vehicle.partsCount \(vehicle.parts.count)")
                            .font(.caption2)
                            .statusBadge(AppTheme.primary)
                    }
                    if let version = activeRuleSetVersion(for: vehicle.code) {
                        LabeledContent("vehicle.ruleSetVersion", value: version)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func activeRuleSetVersion(for code: String) -> String? {
        ruleSets.first { $0.vehicleModelCode == code && $0.isActive }?.version
    }
}
