import SwiftUI
import SwiftData
import UIKit

/// 照片预览与确认：显示拍摄结果与质量状态，确认后执行检测（异步）。
struct PhotoPreviewView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Bindable var flow: InspectionFlowModel
    /// 重拍（父视图 pop 回相机）
    let onRetake: () -> Void
    /// 检测完成（父视图 push 结果页）
    let onFinished: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if let image = flow.capturedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
            }

            if flow.qualityDecision?.verdict == .pass {
                Label("preview.qualityPassed", systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.green)
            } else {
                Label("quality.fail", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 14) {
                Button("preview.retake") {
                    onRetake()
                }
                .buttonStyle(SecondaryActionButtonStyle())
                .disabled(flow.isProcessing)

                Button {
                    runInspection()
                } label: {
                    if flow.isProcessing {
                        ProgressView()
                            .tint(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    } else {
                        Text("preview.start")
                    }
                }
                .buttonStyle(PrimaryActionButtonStyle())
                .disabled(flow.isProcessing)
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .themeBackground()
        .navigationTitle("preview.title")
        .alert("error.title", isPresented: Binding(
            get: { flow.errorMessageKey != nil },
            set: { if !$0 { flow.errorMessageKey = nil } }
        )) {
            Button("common.ok", role: .cancel) {
                flow.errorMessageKey = nil
                flow.errorDetail = nil
            }
        } message: {
            if let key = flow.errorMessageKey {
                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalizedStringKey(key))
                    if let detail = flow.errorDetail {
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func runInspection() {
        Task {
            await flow.runInspection(appState: appState, context: modelContext)
            if flow.result != nil {
                onFinished()
            }
        }
    }
}
