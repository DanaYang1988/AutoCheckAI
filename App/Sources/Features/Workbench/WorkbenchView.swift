import SwiftUI
import SwiftData

/// 工作台：检测主链路入口（车型选择 → 清单 → 相机 → 质量门 → 预览 → 结果，M6 接入）。
/// M5 为骨架：展示最近车型与检测入口占位。
struct WorkbenchView: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \VehicleModelEntity.code) private var vehicles: [VehicleModelEntity]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if appState.isDemoMode {
                        // 演示模式声明放最显眼位置
                        DemoBannerCard()
                    }

                    Button {
                        // M6：进入车型选择
                    } label: {
                        Label("workbench.startInspection", systemImage: "camera.viewfinder")
                            .font(.title3.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(true) // M6 接入检测链路后启用
                    Text("workbench.comingSoon")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("workbench.recentVehicles")
                            .font(.headline)
                        if vehicles.isEmpty {
                            Text("workbench.noVehicles")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(vehicles) { vehicle in
                                VehicleCard(vehicle: vehicle)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                }
                .padding(.vertical)
            }
            .navigationTitle("tab.workbench")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if let username = appState.loggedInUsername {
                        Text(username)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// 演示模式声明卡片（比顶部横幅更完整的一句说明）
private struct DemoBannerCard: View {
    var body: some View {
        Text("demo.banner")
            .font(.footnote.bold())
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color.orange, in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal)
    }
}

/// 车型卡片（M6 车型选择页复用）
struct VehicleCard: View {
    let vehicle: VehicleModelEntity

    var body: some View {
        HStack {
            Image(systemName: "car.side.fill")
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading) {
                Text(vehicle.code).font(.headline)
                Text(vehicle.nameZh).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if !vehicle.isActive {
                Text("workbench.inactiveVehicle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}
