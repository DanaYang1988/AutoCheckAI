import SwiftUI
import SwiftData

@main
struct AutoCheckAIApp: App {
    @State private var appState = AppState()

    private let modelContainer: ModelContainer
    /// 本次启动存储模式（false = 内存降级，需提示用户数据不持久）
    private let persistentStoreIsAvailable: Bool

    init() {
        let result = AppModelContainerFactory.make()
        modelContainer = result.container
        persistentStoreIsAvailable = result.isPersistent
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
                    // 存储模式上报（UI 在降级模式下显示持久化警告横幅）
                    appState.isPersistentStoreAvailable = persistentStoreIsAvailable
                    print("[AutoCheckAI] App 启动完成，持久存储=\(persistentStoreIsAvailable)")
                    // 种子数据导入（幂等；内存降级模式下照常工作）
                    do {
                        try SeedDataImporter.importIfNeeded(context: modelContainer.mainContext)
                        print("[AutoCheckAI] 种子数据导入完成")
                    } catch {
                        print("[AutoCheckAI] 种子数据导入失败：\(error)")
                        assertionFailure("种子数据导入失败：\(error)")
                    }
                }
        }
        .modelContainer(modelContainer)
    }
}
