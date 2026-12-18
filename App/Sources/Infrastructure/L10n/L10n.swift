import SwiftUI
import AutoCheckCore

/// 本地化辅助。文案 key 定义在 Resources/Localizable.xcstrings（en + zh-Hans）。
enum L10n {
    /// InspectionIssue.messageKey → LocalizedStringKey。
    /// key 缺失时 SwiftUI 显示 key 本身，便于开发期发现遗漏。
    static func issueMessage(_ messageKey: String) -> LocalizedStringKey {
        LocalizedStringKey(messageKey)
    }

    /// 场景名 → 本地化 key
    static func scenarioKey(_ scenario: ScriptedScenario) -> LocalizedStringKey {
        LocalizedStringKey("scenario.\(scenario.rawValue)")
    }

    /// 裁决 → 本地化 key
    static func verdictKey(_ verdict: InspectionVerdict) -> LocalizedStringKey {
        LocalizedStringKey("verdict.\(verdict.rawValue)")
    }

    /// 裁决显示颜色：OK 绿 / 复核 黄 / NG 红（主题色板，见 AppTheme）
    static func verdictColor(_ verdict: InspectionVerdict) -> Color {
        AppTheme.verdictColor(verdict)
    }
}
