import SwiftUI
import SwiftData

/// 首页 Dashboard：四入口（开始检测/车型管理/零件库/检测记录）+ 检测流程导航编排。
/// 设计：白色背景、深蓝主色（AppTheme）、工业软件风格。
struct WorkbenchView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \VehicleModelEntity.code) private var vehicles: [VehicleModelEntity]
    @Query(sort: \PartEntity.partIDRaw) private var parts: [PartEntity]
    @Query(sort: \InspectionRecordEntity.createdAt, order: .reverse) private var records: [InspectionRecordEntity]
    @Query private var collectionImages: [CaptureImageEntity]

    private var collectionImageCount: Int { collectionImages.count }

    @State private var path: [WorkbenchRoute] = []
    @State private var flow = InspectionFlowModel()

    /// 检测链路基础步数：[车型选择, 零件清单, 相机]
    private let cameraStepIndex = 2

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 20) {
                    header

                    if appState.isDemoMode {
                        DemoBannerCard()
                    }

                    entryGrid

                    if !vehicles.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("workbench.recentVehicles")
                                .font(.headline)
                                .foregroundStyle(AppTheme.primaryDark)
                            ForEach(vehicles) { vehicle in
                                VehicleCard(vehicle: vehicle)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical)
            }
            .themeBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text("dashboard.title")
                        .font(.title2.bold())
                        .foregroundStyle(AppTheme.primaryDark)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let username = appState.loggedInUsername {
                        Text(username)
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(AppTheme.primary, in: Capsule())
                    }
                }
            }
            .navigationDestination(for: WorkbenchRoute.self) { route in
                destination(for: route)
            }
        }
    }

    // MARK: - 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("AutoCheck AI")
                .font(.title.bold())
                .foregroundStyle(.white)
            Text("login.subtitle")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(
            LinearGradient(
                colors: [AppTheme.primary, AppTheme.primaryDark],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16)
        )
        .padding(.horizontal)
    }

    // MARK: - 四入口

    private var entryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
            DashboardEntry(
                title: "workbench.startInspection",
                systemImage: "camera.viewfinder",
                count: nil,
                filled: true
            ) {
                flow.reset()
                path.append(.vehicleSelection)
            }

            DashboardEntry(
                title: "dashboard.vehicleManagement",
                systemImage: "car.side",
                count: vehicles.count
            ) {
                path.append(.vehicleManagement)
            }

            DashboardEntry(
                title: "dashboard.partsLibrary",
                systemImage: "shippingbox",
                count: parts.count
            ) {
                path.append(.partsLibrary)
            }

            DashboardEntry(
                title: "dashboard.records",
                systemImage: "clock.arrow.circlepath",
                count: records.count
            ) {
                path.append(.history)
            }

            DashboardEntry(
                title: "dashboard.collection",
                systemImage: "tray.full",
                count: collectionImageCount
            ) {
                path.append(.collection)
            }

            DashboardEntry(
                title: "dashboard.qrScan",
                systemImage: "qrcode.viewfinder",
                count: nil
            ) {
                path.append(.qrScan)
            }

            DashboardEntry(
                title: "dashboard.referenceMatch",
                systemImage: "square.on.square.dashed",
                count: nil
            ) {
                path.append(.referenceMatch)
            }
        }
        .padding(.horizontal)
    }

    // MARK: - 导航

    @ViewBuilder
    private func destination(for route: WorkbenchRoute) -> some View {
        switch route {
        case .vehicleSelection:
            VehicleSelectionView(flow: flow) {
                path.append(.checklist)
            }

        case .checklist:
            if let ruleSet = flow.ruleSet {
                PartsChecklistView(ruleSet: ruleSet, highlightedPartID: flow.presetPartIDRaw) {
                    // 开拍前清掉上一轮拍摄产物（保留车型/规则集选择）
                    flow.reset()
                    path.append(.camera)
                }
            } else {
                ContentUnavailableView("checklist.noRuleset", systemImage: "exclamationmark.triangle")
            }

        case .camera:
            CaptureFlowView(flow: flow) {
                if flow.qualityDecision?.verdict == .pass {
                    path.append(.preview)
                } else {
                    path.append(.qualityGate)
                }
            }

        case .qualityGate:
            QualityGateResultView(flow: flow,
                onRetake: { popToCamera() },
                onContinue: { path.append(.preview) })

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

        case .vehicleManagement:
            VehicleManagementView()

        case .partsLibrary:
            PartsLibraryView()

        case .history:
            HistoryListView()

        case .collection:
            CollectionHomeView()

        case .qrScan:
            QRScanView { modelCode, partIDRaw in
                // 扫码自动调用对应零件检测程序：预置车型/规则集/零件，直接进检测链路
                flow.reset()
                flow.vehicleCode = modelCode
                flow.presetPartIDRaw = partIDRaw
                if let ruleSet = InspectionFlowModel.activeRuleSet(for: modelCode, context: modelContext) {
                    flow.ruleSet = ruleSet
                    path.removeLast() // 退出扫码页
                    path.append(.checklist)
                } else {
                    flow.errorMessageKey = "checklist.noRuleset"
                }
            }

        case .referenceMatch:
            ReferenceMatchView()
        }
    }

    /// 弹回相机步骤（保留 [车型选择, 零件清单, 相机] 前缀）
    private func popToCamera() {
        if path.count > cameraStepIndex + 1 {
            path.removeLast(path.count - cameraStepIndex - 1)
        }
    }
}

/// Dashboard 入口卡片：图标 + 标题 + 数量角标；filled 为深蓝填充主入口
struct DashboardEntry: View {
    let title: LocalizedStringKey
    let systemImage: String
    let count: Int?
    var filled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(filled ? Color.white.opacity(0.2) : AppTheme.primaryLight)
                            .frame(width: 42, height: 42)
                        Image(systemName: systemImage)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(filled ? .white : AppTheme.primary)
                    }
                    Spacer()
                    if let count {
                        Text("\(count)")
                            .font(.subheadline.bold())
                            .foregroundStyle(AppTheme.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AppTheme.primaryLight, in: Capsule())
                    }
                }
                Text(title)
                    .font(.subheadline.bold())
                    .foregroundStyle(filled ? .white : AppTheme.primaryDark)
                    .multilineTextAlignment(.leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(filled ? AppTheme.primary : Color.white)
                    .shadow(color: .black.opacity(0.06), radius: 6, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(filled ? Color.clear : AppTheme.cardBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

/// 演示模式声明卡片
private struct DemoBannerCard: View {
    var body: some View {
        Text("demo.banner")
            .font(.footnote.bold())
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(AppTheme.demo, in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal)
    }
}

/// 车型卡片（首页与车型管理页共用）
struct VehicleCard: View {
    let vehicle: VehicleModelEntity

    var body: some View {
        HStack {
            Image(systemName: "car.side.fill")
                .font(.title2)
                .foregroundStyle(AppTheme.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(vehicle.code).font(.headline).foregroundStyle(AppTheme.primaryDark)
                Text(vehicle.nameZh).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Text(LocalizedStringKey("vehicle.category.\(vehicle.categoryRaw)"))
                .font(.caption2)
                .statusBadge(AppTheme.primary)
        }
        .themeCard()
    }
}
