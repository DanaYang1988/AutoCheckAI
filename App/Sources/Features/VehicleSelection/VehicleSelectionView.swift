import SwiftUI
import SwiftData
import AutoCheckCore

/// 车型选择：选中后加载该车型当前激活的规则集（Core 解码），进入零件清单。
struct VehicleSelectionView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \VehicleModelEntity.code) private var vehicles: [VehicleModelEntity]
    @Bindable var flow: InspectionFlowModel
    /// 选中并加载规则集成功后的回调（父视图 push checklist）
    let onSelected: () -> Void

    private var bodyVehicles: [VehicleModelEntity] { vehicles.filter { $0.categoryRaw == "body" && $0.isActive } }
    private var assemblyVehicles: [VehicleModelEntity] { vehicles.filter { $0.categoryRaw == "assembly" && $0.isActive } }

    var body: some View {
        List {
            Section("vehicle.category.body") {
                vehicleButtons(bodyVehicles)
            }
            Section("vehicle.category.assembly") {
                vehicleButtons(assemblyVehicles)
            }
        }
        .themeBackground()
        .navigationTitle("vehicle.title")
        .navigationBarTitleDisplayMode(.inline)
        .alert("error.title", isPresented: Binding(
            get: { flow.errorMessageKey != nil },
            set: { if !$0 { flow.errorMessageKey = nil } }
        )) {
            Button("common.ok", role: .cancel) { flow.errorMessageKey = nil }
        } message: {
            if let key = flow.errorMessageKey {
                Text(LocalizedStringKey(key))
            }
        }
    }

    @ViewBuilder
    private func vehicleButtons(_ list: [VehicleModelEntity]) -> some View {
        if list.isEmpty {
            Text("vehicle.none")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            ForEach(list) { vehicle in
                Button {
                    select(vehicle)
                } label: {
                    VehicleCard(vehicle: vehicle)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func select(_ vehicle: VehicleModelEntity) {
        flow.vehicleCode = vehicle.code
        guard let ruleSet = activeRuleSet(for: vehicle.code) else {
            flow.errorMessageKey = "checklist.noRuleset"
            return
        }
        flow.ruleSet = ruleSet
        onSelected()
    }

    /// 该车型当前激活的规则集（payloadJSON 由 Core 的 AssemblyRuleSet 解码）
    private func activeRuleSet(for code: String) -> AssemblyRuleSet? {
        let descriptor = FetchDescriptor<RuleSetEntity>(
            predicate: #Predicate { $0.vehicleModelCode == code && $0.isActive }
        )
        guard let entity = try? modelContext.fetch(descriptor).first,
              let ruleSet = try? JSONDecoder().decode(AssemblyRuleSet.self, from: entity.payloadJSON) else {
            return nil
        }
        return ruleSet
    }
}
