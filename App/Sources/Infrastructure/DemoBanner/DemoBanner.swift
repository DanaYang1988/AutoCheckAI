import SwiftUI

/// 全局演示模式横幅：橙色、固定在顶部，任何演示检测界面必须展示。
/// 诚实性硬要求：无真实模型时，"演示"信息不允许被遗漏或弱化。
struct DemoBanner: View {
    var body: some View {
        Text("demo.banner")
            .font(.footnote.bold())
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(Color.orange)
    }
}

extension View {
    /// 在视图顶部固定插入演示横幅（safeAreaInset 不遮挡内容）
    func demoBanner() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            DemoBanner()
        }
    }
}
