import AVFoundation
import SwiftUI
import UIKit

/// 相机视图薄壳：只负责把 CameraService 接入 UIKit 视图层级与 SwiftUI 绑定，
/// 相机逻辑全部在 CameraService（独立服务，见 CameraService.swift）。
/// 模拟器无相机时由 CaptureFlowView 降级为 PhotosPicker，不进入本视图。
struct CameraView: UIViewControllerRepresentable {
    /// 快门触发计数（递增一次拍一张）
    @Binding var captureTrigger: Int
    /// 手动对焦点（视图坐标，设置后控制器消费并置 nil）
    @Binding var focusPoint: CGPoint?
    /// 变焦倍率（1 = 原图，2 = 特写）
    @Binding var zoomFactor: CGFloat
    /// 拍摄完成回调（JPEG Data，方向归一化由调用方处理）
    let onCapture: (Data) -> Void

    func makeUIViewController(context: Context) -> CameraViewController {
        let controller = CameraViewController()
        controller.onCapture = onCapture
        controller.apply(captureTrigger: captureTrigger, focusPoint: nil, zoom: zoomFactor)
        return controller
    }

    func updateUIViewController(_ uiViewController: CameraViewController, context: Context) {
        uiViewController.onCapture = onCapture
        uiViewController.apply(captureTrigger: captureTrigger, focusPoint: focusPoint, zoom: zoomFactor)
        // 对焦点只消费一次
        if focusPoint != nil {
            DispatchQueue.main.async { self.focusPoint = nil }
        }
    }
}

/// 薄壳控制器：预览层挂载、权限编排、绑定消费。
final class CameraViewController: UIViewController {
    private let service = CameraService()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var isStarted = false
    /// nil = 首次 apply 只记录计数不拍摄（避免视图创建即触发快门）
    private var lastCaptureTrigger: Int?
    private var lastZoom: CGFloat = 1
    private var permissionDeniedOverlay: UILabel?

    var onCapture: ((Data) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        // 方向同步（真机"视野不对"根因）：预览层连接方向不跟随界面旋转会画面错位。
        // 必须 beginGenerating——否则 iPad 上设备方向通知可能不派发
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(
            self, selector: #selector(deviceOrientationChanged),
            name: UIDevice.orientationDidChangeNotification, object: nil
        )
        Task {
            await setup()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if isStarted == false, CameraService.authorizationStatus == .authorized {
            service.start()
            isStarted = true
        }
        syncOrientation()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        service.stop()
        isStarted = false
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.syncOrientation()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
        // 布局尺寸变化 = 旋转已发生：兜底再同步一次（旋转事件的最后保险）
        syncOrientation()
    }

    @objc private func deviceOrientationChanged() {
        syncOrientation()
    }

    /// 预览层 + 拍摄连接方向与当前界面方向对齐（与系统相机表现一致）。
    /// 用 iOS 17 videoRotationAngle 角度直给（0/90/180/270），规避枚举交叉歧义；
    /// 界面方向优先，设备方向兜底，两者都无效保持上次值。
    private func syncOrientation() {
        guard let previewLayer else { return }
        let angle: CGFloat? =
            (view.window?.windowScene?.interfaceOrientation)?.videoRotationAngle
            ?? UIDevice.current.orientation.videoRotationAngle
        guard let angle else { return }
        if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        service.setVideoRotationAngle(angle)
        updateDebugLabel(angle: angle)
    }

    // MARK: - 方向调试角标（临时，真机排查用；0.4.7 版内置，确认后移除）

    private var debugLabel: UILabel?

    private func updateDebugLabel(angle: CGFloat) {
        let ui = view.window?.windowScene?.interfaceOrientation
        let text = "IFC=\(ui.map(String.init(describing:)) ?? "-") ANG=\(Int(angle)) B=\(Int(view.bounds.width))x\(Int(view.bounds.height))"
        if debugLabel == nil {
            let label = UILabel()
            label.font = .systemFont(ofSize: 11, weight: .bold)
            label.textColor = .white
            label.backgroundColor = UIColor.black.withAlphaComponent(0.55)
            label.layer.cornerRadius = 4
            label.layer.masksToBounds = true
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
                label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8)
            ])
            debugLabel = label
        }
        debugLabel?.text = text
    }

    /// SwiftUI 绑定变化入口：快门/对焦/变焦
    func apply(captureTrigger: Int, focusPoint: CGPoint?, zoom: CGFloat) {
        if zoom != lastZoom {
            lastZoom = zoom
            service.setZoom(zoom)
        }
        if let focusPoint, let layer = previewLayer {
            service.focusAndExpose(atViewPoint: focusPoint, in: layer)
        }
        if let last = lastCaptureTrigger, captureTrigger != last {
            capture()
        }
        lastCaptureTrigger = captureTrigger
    }

    private func capture() {
        Task {
            do {
                let data = try await service.capturePhoto()
                onCapture?(data)
            } catch {
                // 拍摄失败：静默忽略（用户可再按快门）；错误详情可在真机测试阶段增强
            }
        }
    }

    // MARK: - 初始化编排

    private func setup() async {
        guard CameraService.isBackCameraAvailable else {
            showMessage(NSLocalizedString("camera.unavailable", comment: ""))
            return
        }
        switch CameraService.authorizationStatus {
        case .authorized:
            configureAndStart()
        case .notDetermined:
            if await CameraService.requestAccess() {
                configureAndStart()
            } else {
                showMessage(NSLocalizedString("capture.permissionDenied", comment: ""))
            }
        default:
            showMessage(NSLocalizedString("capture.permissionDenied", comment: ""))
        }
    }

    private func configureAndStart() {
        do {
            try service.configure()
            let layer = service.makePreviewLayer()
            layer.frame = view.bounds
            view.layer.insertSublayer(layer, at: 0)
            previewLayer = layer
            service.start()
            isStarted = true
            // 预览层创建后才补首次方向同步——启动时设备已横屏的场景，
            // viewWillAppear 时的同步因层尚未创建被跳过（真机"打开就是反的"根因）
            syncOrientation()
        } catch {
            showMessage(NSLocalizedString("camera.unavailable", comment: ""))
        }
    }

    private func showMessage(_ text: String) {
        let label = UILabel()
        label.text = text
        label.textColor = .white
        label.numberOfLines = 0
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        permissionDeniedOverlay = label
    }
}
