import SwiftUI
import SwiftData

/// 工作台：检测主链路入口与导航编排。
/// 导航路径（WorkbenchRoute）只描述步骤，流程数据在 InspectionFlowModel。
struct WorkbenchView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \VehicleModelEntity.code) private var vehicles: [VehicleModelEntity]

    @State private var path: [WorkbenchRoute] = []
    @State private var flow = InspectionFlowModel()

    /// 检测链路基础步数：[车型选择, 零件清单, 相机]
    private let cameraStepIndex = 2

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 20) {
                    if appState.isDemoMode {
                        DemoBannerCard()
                    }

                    Button {
                        flow.reset()
                        path.append(.vehicleSelection)
                    } label: {
                        Label("workbench.startInspection", systemImage: "camera.viewfinder")
                            .font(.title3.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)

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
            .navigationDestination(for: WorkbenchRoute.self) { route in
                destination(for: route)
            }
        }
    }

    @ViewBuilder
    private func destination(for route: WorkbenchRoute) -> some View {
        switch route {
        case .vehicleSelection:
            VehicleSelectionView(flow: flow) {
                path.append(.checklist)
            }

        case .checklist:
            if let ruleSet = flow.ruleSet {
                PartsChecklistView(ruleSet: ruleSet) {
                    // 开拍前清掉上一轮拍摄产物（保留车型/规则集选择）
                    flow.reset()
                    path.append(.camera)
                }
            } else {
                ContentUnavailableView("checklist.noRuleset", systemImage: "exclamationmark.triangle")
            }

        case .camera:
            CaptureFlowView(flow: flow) {
                // 拍摄 + 质量门完成：合格进预览，不合格进质量门结果页
                if flow.qualityDecision?.verdict == .pass {
                    path.append(.preview)
                } else {
                    path.append(.qualityGate)
                }
            }

        case .qualityGate:
            QualityGateResultView(flow: flow,
                onRetake: {
                    popToCamera()
                },
                onContinue: {
                    path.append(.preview)
                })

        case .preview:
            PhotoPreviewView(flow: flow,
                onRetake: {
                    flow.reset()
                    popToCamera()
                },
                onFinished: {
                    path.append(.inspectionResult)
                })

        case .inspectionResult:
            InspectionResultView(flow: flow,
                onFinish: {
                    path.removeLast(path.count)
                },
                onRetake: {
                    flow.reset()
                    popToCamera()
                })
        }
    }

    /// 弹回相机步骤（保留 [车型选择, 零件清单, 相机] 前缀）
    private func popToCamera() {
        if path.count > cameraStepIndex + 1 {
            path.removeLast(path.count - cameraStepIndex - 1)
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

/// 车型卡片（工作台与车型选择页共用）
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
