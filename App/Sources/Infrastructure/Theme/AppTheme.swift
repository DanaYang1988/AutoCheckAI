import SwiftUI
import AutoCheckCore

/// AutoCheck AI 设计系统：专业工业软件风格。
/// 白色背景 + 深蓝主色；状态色：OK 绿 / NG 红 / 复核 黄。
/// 演示标记刻意保留橙色——必须醒目，不与主题色混淆（诚实性原则）。
enum AppTheme {
    // MARK: - 主色板（工业深海军蓝）

    static let primary = Color(red: 0.086, green: 0.275, blue: 0.431)      // #16466E
    static let primaryDark = Color(red: 0.055, green: 0.180, blue: 0.302)  // #0E2E4D
    static let primaryLight = Color(red: 0.910, green: 0.945, blue: 0.973) // #E8F1F8
    static let background = Color.white
    static let cardBorder = Color(red: 0.880, green: 0.900, blue: 0.925)

    // MARK: - 状态色

    static let ok = Color(red: 0.118, green: 0.557, blue: 0.239)     // #1E8E3D
    static let ng = Color(red: 0.851, green: 0.161, blue: 0.145)     // #D92925
    static let review = Color(red: 0.976, green: 0.671, blue: 0.000) // #F9AB00

    /// 演示标记（醒目警示，不与状态色混淆）
    static let demo = Color.orange

    /// 裁决 → 状态色
    static func verdictColor(_ verdict: InspectionVerdict) -> Color {
        switch verdict {
        case .ok: ok
        case .review: review
        case .ng: ng
        }
    }
}

// MARK: - 按钮样式

/// 主操作按钮：深蓝底、白字、圆角 12
struct PrimaryActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(AppTheme.primary, in: RoundedRectangle(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// 次操作按钮：浅蓝底、深蓝字、圆角 12
struct SecondaryActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(AppTheme.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(AppTheme.primaryLight, in: RoundedRectangle(cornerRadius: 12))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

// MARK: - 卡片与通用修饰

extension View {
    /// 白色卡片：圆角、细边框、轻阴影
    func themeCard() -> some View {
        self
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.06), radius: 6, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
            )
    }

    /// 页面统一白色背景
    func themeBackground() -> some View {
        self.background(AppTheme.background)
    }

    /// 状态小徽章（OK 绿 / NG 红 / 复核 黄）
    func statusBadge(_ color: Color) -> some View {
        self
            .font(.caption2.bold())
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }
}
