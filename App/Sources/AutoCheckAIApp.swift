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
        if let container = try? ModelContainer(for: schema) {
            modelContainer = container
        } else if let fallback = try? ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        ) {
            // 磁盘存储不可用（沙箱限制/存储损坏/开发期 schema 迁移失败）时降级为内存存储：
            // App 保持可用、种子数据照常导入，但检测记录不持久化。
            // 不 fatalError——异常情况不能让 App 崩溃（原始需求第 10 条）。
            modelContainer = fallback
        } else {
            // 连内存容器都无法创建才是真正不可恢复的情况
            fatalError("SwiftData 容器初始化失败（磁盘与内存均不可用）")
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
