import PhotosUI
import SwiftUI
import UIKit
import AutoCheckCore

/// 拍摄页：相机实时画面（模拟器降级 PhotosPicker）+ ROI 引导框 + 快门。
/// 拍摄成功后立即执行质量门，由父视图根据结果决定跳转（不合格→质量门页，合格→预览）。
struct CaptureFlowView: View {
    @Environment(AppState.self) private var appState
    @Bindable var flow: InspectionFlowModel
    /// 拍摄 + 质量门完成后的回调（父视图 push 目标页）
    let onCaptured: () -> Void

    var body: some View {
        ZStack {
            #if targetEnvironment(simulator)
            simulatorPicker
            #else
            CameraView(onCapture: handleCapture)
            #endif

            // ROI 引导框（zone 并集外扩 10%）
            if let roi = flow.guideROI() {
                ROIOverlay(roi: roi)
            }

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    #if !targetEnvironment(simulator)
                    ShutterButton {
                        capture()
                    }
                    #endif
                    Spacer()
                }
                .padding(.bottom, 24)
            }
        }
        .navigationBarBackButtonHidden(false)
        .alert("error.title", isPresented: Binding(
            get: { flow.errorMessageKey != nil },
            set: { if !$0 { flow.errorMessageKey = nil } }
        )) {
            Button("common.ok", role: .cancel) { flow.errorMessageKey = nil }
        } message: {
            if let key = flow.errorMessageKey {
                Text(LocalizedStringKey(key))
            }
        }
    }

    // MARK: - 真机：AVCaptureSession 拍摄

    private func capture() {
        // 通过 NotificationCenter 让 UIKit 层快门——简化为直接调用共享控制器不可行，
        // 这里用通知机制驱动 CameraViewController.capturePhoto()
        NotificationCenter.default.post(name: .captureRequested, object: nil)
    }

    // MARK: - 模拟器：PhotosPicker 选图兜底

    @State private var pickerItem: PhotosPickerItem?

    private var simulatorPicker: some View {
        PhotosPicker(selection: $pickerItem, matching: .images) {
            ContentUnavailableView {
                Label("capture.simulatorHint", systemImage: "photo.on.rectangle")
            } description: {
                Text("capture.simulatorHintDetail")
            }
        }
        .onChange(of: pickerItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await MainActor.run { handleCapture(data) }
                }
            }
        }
    }

    // MARK: - 拍摄完成处理

    private func handleCapture(_ data: Data) {
        guard let image = UIImage(data: data)?.normalizedOrientation() else {
            flow.errorMessageKey = "error.imageProcessing"
            return
        }
        flow.capturedImage = image
        flow.runQualityGate()
        onCaptured()
    }
}

/// 快门按钮
struct ShutterButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .strokeBorder(.white, lineWidth: 4)
                .frame(width: 72, height: 72)
                .overlay(Circle().fill(.white).padding(6))
        }
        .accessibilityLabel(Text("capture.shutter"))
    }
}

/// ROI 引导框（黄色虚线）。归一化坐标直接映射到取景画面
/// （preview 为 aspectFill，画面边缘裁剪会带来轻微偏差，见 Docs/device-verification-checklist.md）。
struct ROIOverlay: View {
    let roi: BoundingBox

    var body: some View {
        GeometryReader { geometry in
            Path { path in
                let rect = CGRect(
                    x: CGFloat(roi.x) * geometry.size.width,
                    y: CGFloat(roi.y) * geometry.size.height,
                    width: CGFloat(roi.width) * geometry.size.width,
                    height: CGFloat(roi.height) * geometry.size.height
                )
                path.addRect(rect)
            }
            .stroke(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .fill(.yellow.opacity(0.85))
        }
        .allowsHitTesting(false)
    }
}

/// 快门通知（UIKit 层监听）
extension Notification.Name {
    static let captureRequested = Notification.Name("autocheck.capture.requested")
}
