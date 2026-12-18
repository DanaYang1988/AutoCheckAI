import Foundation
import Observation
import AutoCheckCore

/// 全局应用状态（环境注入）。
/// 显式 @MainActor：不依赖 SWIFT_DEFAULT_ACTOR_ISOLATION build setting
/// （该设置需 Xcode 26 才生效，CI 工具链版本有差异）。
@Observable
@MainActor
final class AppState {
    /// 当前登录工号；nil = 未登录（登录门覆盖整个 App）
    var loggedInUsername: String? {
        didSet {
            UserDefaults.standard.set(loggedInUsername, forKey: Self.usernameKey)
        }
    }

    /// 持久化存储是否可用（false = 内存降级模式，UI 显示"数据不会持久保存"横幅；
    /// 由 AutoCheckAIApp 启动后按容器工厂结果上报，默认 true 避免启动闪烁）
    var isPersistentStoreAvailable: Bool = true

    /// 演示模式开关：开启时使用 ScriptedDemoDetectionService，
    /// 全链路显示橙色横幅、记录带"演示"章（诚实性硬要求）
    var isDemoMode: Bool {
        didSet {
            UserDefaults.standard.set(isDemoMode, forKey: Self.demoModeKey)
        }
    }

    /// 演示场景（设置页切换）
    var scenario: ScriptedScenario {
        didSet {
            UserDefaults.standard.set(scenario.rawValue, forKey: Self.scenarioKey)
        }
    }

    private static let usernameKey = "appstate.username"
    private static let demoModeKey = "appstate.demoMode"
    private static let scenarioKey = "appstate.scenario"

    init() {
        loggedInUsername = UserDefaults.standard.string(forKey: Self.usernameKey)
        isDemoMode = UserDefaults.standard.object(forKey: Self.demoModeKey) as? Bool ?? true
        let scenarioRaw = UserDefaults.standard.string(forKey: Self.scenarioKey) ?? ""
        scenario = ScriptedScenario(rawValue: scenarioRaw) ?? .normal
    }

    func logout() {
        loggedInUsername = nil
    }
}
