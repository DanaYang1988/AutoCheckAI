import PhotosUI
import SwiftUI
import UIKit
import AutoCheckCore

/// 拍照检测页：相机实时预览（模拟器降级 PhotosPicker）+ ROI 引导框 + 点击对焦 +
/// 原图/特写切换 + 拍摄提示条（距离/角度/光线）+ 快门。
/// 拍摄成功后立即执行质量门（含分辨率门），由父视图决定跳转（不合格→质量门页，合格→预览）。
struct CaptureFlowView: View {
    @Environment(AppState.self) private var appState
    @Bindable var flow: InspectionFlowModel
    /// 拍摄 + 质量门完成后的回调（父视图 push 目标页）
    let onCaptured: () -> Void

    @State private var captureTrigger = 0
    @State private var focusPoint: CGPoint?
    @State private var zoomFactor: CGFloat = 1
    @State private var pickerItem: PhotosPickerItem?

    var body: some View {
        ZStack {
            #if targetEnvironment(simulator)
            simulatorPicker
            #else
            cameraWithGestures
            #endif

            // ROI 引导框（zone 并集外扩 10%）
            if let roi = flow.guideROI() {
                ROIOverlay(roi: roi)
            }

            VStack {
                Spacer()
                guideHints
                controlBar
            }
        }
        .themeBackground()
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: pickerItem) { _, newItem in
            // 相册选图 → 同一检测管线（质量门 → 识别 → 规则引擎），与拍照结果一视同仁
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await MainActor.run { handleCapture(data) }
                }
            }
        }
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

    // MARK: - 真机：相机 + 点击对焦 + 对焦框动画

    private var cameraWithGestures: some View {
        CameraView(
            captureTrigger: $captureTrigger,
            focusPoint: $focusPoint,
            zoomFactor: $zoomFactor,
            onCapture: handleCapture,
            onError: { flow.errorMessageKey = "error.imageProcessing" }
        )
        .overlay {
            if let focusPoint {
                FocusReticle()
                    .position(focusPoint)
                    .transition(.scale)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { location in
            withAnimation(.easeOut(duration: 0.15)) {
                focusPoint = location
            }
            // 0.9 秒后收起对焦框
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                withAnimation { focusPoint = nil }
            }
        }
    }

    // MARK: - 模拟器：PhotosPicker 选图兜底

    private var simulatorPicker: some View {
        PhotosPicker(selection: $pickerItem, matching: .images) {
            ContentUnavailableView {
                Label("capture.simulatorHint", systemImage: "photo.on.rectangle")
            } description: {
                Text("capture.simulatorHintDetail")
            }
        }
    }

    // MARK: - 拍摄提示条（距离/角度/光线）

    private var guideHints: some View {
        HStack(spacing: 8) {
            HintChip(icon: "ruler", text: "capture.guide.distance")
            HintChip(icon: "square.dashed", text: "capture.guide.angle")
            HintChip(icon: "sun.max", text: "capture.guide.light")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.black.opacity(0.45), in: Capsule())
        .padding(.bottom, 10)
    }

    // MARK: - 控制条：原图/特写 + 快门

    private var controlBar: some View {
        HStack {
            // 原图/特写切换
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    zoomFactor = zoomFactor > 1.2 ? 1 : 2
                }
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: zoomFactor > 1.2 ? "plus.magnifyingglass" : "1.magnifyingglass")
                        .font(.system(size: 18, weight: .semibold))
                    Text(zoomFactor > 1.2 ? "capture.mode.closeup" : "capture.mode.full")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(.white)
                .frame(width: 64, height: 44)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
            }

            Spacer()

            #if !targetEnvironment(simulator)
            // 相册选图：上传已有照片走同一检测管线（质量门→识别→规则引擎）
            PhotosPicker(selection: $pickerItem, matching: .images) {
                VStack(spacing: 2) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 18, weight: .semibold))
                    Text("capture.importPhoto")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(.white)
                .frame(width: 64, height: 44)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
            }

            ShutterButton {
                captureTrigger += 1
            }
            #endif

            Spacer()

            // 占位保持快门居中
            Color.clear.frame(width: 64, height: 44)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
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

/// 对焦框（点击对焦时的视觉反馈）
struct FocusReticle: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .strokeBorder(AppTheme.review, lineWidth: 1.5)
            .frame(width: 64, height: 64)
            .overlay(
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.review)
                    .offset(y: -26)
            )
            .allowsHitTesting(false)
    }
}

/// 拍摄提示小徽章
struct HintChip: View {
    let icon: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10))
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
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
