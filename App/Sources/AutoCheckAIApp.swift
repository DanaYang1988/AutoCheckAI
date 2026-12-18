import SwiftUI
import SwiftData

@main
struct AutoCheckAIApp: App {
    @State private var appState = AppState()

    private let modelContainer: ModelContainer

    init() {
        let schema = Schema([
            UserEntity.self,
            VehicleModelEntity.self,
            PartEntity.self,
            RuleSetEntity.self,
            MLModelInfoEntity.self,
            InspectionRecordEntity.self
        ])
        do {
            modelContainer = try ModelContainer(for: schema)
        } catch {
            // 开发期 schema 未定型，迁移失败直接终止（删 App 重装即重建，种子数据自动导入）；
            // 发版后改为 VersionedSchema 正式迁移
            fatalError("SwiftData 容器初始化失败：\(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                // 工业工具类 App 固定浅色模式，保证白底主题一致
                .preferredColorScheme(.light)
                .tint(AppTheme.primary)
                .environment(appState)
                .environment(\.modelContext, modelContainer.mainContext)
                // 登录门：未登录时覆盖整个 App（本地模拟登录，见 LoginView）
                .fullScreenCover(isPresented: Binding(
                    get: { appState.loggedInUsername == nil },
                    set: { _ in } // 关闭只由登录成功触发
                )) {
                    LoginView()
                        .environment(appState)
                }
                .task {
                    // 种子数据导入（幂等）
                    do {
                        try SeedDataImporter.importIfNeeded(context: modelContainer.mainContext)
                    } catch {
                        assertionFailure("种子数据导入失败：\(error)")
                    }
                }
        }
        .modelContainer(modelContainer)
    }
}
