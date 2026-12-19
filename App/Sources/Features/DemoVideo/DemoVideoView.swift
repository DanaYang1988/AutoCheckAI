import AVKit
import SwiftUI

/// 内置演示视频播放页（登录页/设置页入口，sheet 弹出）。
/// 视频为程序化生成的 UI 走查（tools/demo-video/make_demo_video.py 可复现），
/// 画面与 App 同主题且全程带"演示"标识——诚实性原则：播放器本身
/// 也以橙色章标注演示性质，视频片尾有相同声明。
struct DemoVideoView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: 0) {
            // 顶栏：橙色演示章 + 关闭
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "play.rectangle.fill")
                    Text("demo.video.badge")
                        .font(.caption.bold())
                }
                .foregroundStyle(AppTheme.demo)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(AppTheme.demo.opacity(0.12), in: Capsule())

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel(Text("demo.video.close"))
            }
            .padding(.horizontal)
            .padding(.vertical, 10)

            if let player {
                VideoPlayer(player: player)
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .background(Color.black)
            } else {
                Spacer()
                ContentUnavailableView(
                    "demo.video.missingTitle",
                    systemImage: "video.slash",
                    description: Text("demo.video.missingDetail")
                )
                Spacer()
            }

            Text("demo.video.disclaimer")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding()
        }
        .background(AppTheme.primaryDark)
        .onAppear {
            guard player == nil else { return }
            if let url = Bundle.main.url(forResource: "demo-video", withExtension: "mp4") {
                let created = AVPlayer(url: url)
                created.play()
                player = created
            }
        }
        .onDisappear {
            player?.pause()
        }
    }
}
