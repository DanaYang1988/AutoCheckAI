import AVFoundation
import SwiftUI
import UIKit

// AVCaptureSession/PhotoOutput 是 ObjC 类、SDK 未声明 Sendable；
// 我们只在 sessionQueue 串行队列上使用它们（单一队列访问 = 事实线程安全），
// 以 @unchecked Sendable 声明换取在 @Sendable 闭包中按值捕获（Apple 官方示例同款做法）。
extension AVCaptureSession: @unchecked Sendable {}
extension AVCapturePhotoOutput: @unchecked Sendable {}

/// 相机拍摄视图（UIViewRepresentable 包装 AVCaptureSession）。
/// 模拟器无相机，由 CaptureFlowView 降级为 PhotosPicker，不进入本视图。
struct CameraView: UIViewControllerRepresentable {
    /// 拍摄完成回调（原始 JPEG Data，方向归一化由调用方处理）
    let onCapture: (Data) -> Void

    func makeUIViewController(context: Context) -> CameraViewController {
        let controller = CameraViewController()
        controller.onCapture = onCapture
        return controller
    }

    func updateUIViewController(_ uiViewController: CameraViewController, context: Context) {
        uiViewController.onCapture = onCapture
    }
}

final class CameraViewController: UIViewController, AVCapturePhotoCaptureDelegate {
    // AVFoundation 对象的全部使用（配置/启停/拍摄）统一派发到 sessionQueue 串行执行，
    // 配合文件顶部的 @unchecked Sendable 声明在 Swift 6 下按值捕获。
    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "autocheck.camera.session")

    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var permissionDeniedOverlay: UILabel?

    var onCapture: ((Data) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupPreview()
        // 快门通知（CaptureFlowView 的 ShutterButton 触发）
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleCaptureRequested),
            name: .captureRequested,
            object: nil
        )
        Task {
            await checkPermissionAndConfigure()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// 快门通知处理。NotificationCenter 选择器在 post 线程回调——
    /// 当前唯一 post 点（CaptureFlowView 的按钮动作）在主线程，
    /// 若未来从后台线程 post 需在此显式切回主线程。
    @objc private func handleCaptureRequested() {
        capturePhoto()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sessionQueue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    // MARK: - 配置

    private func setupPreview() {
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.insertSublayer(layer, at: 0)
        previewLayer = layer
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    private func checkPermissionAndConfigure() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureSession()
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .video) {
                configureSession()
            } else {
                showPermissionDenied()
            }
        default:
            showPermissionDenied()
        }
    }

    private func configureSession() {
        guard session.inputs.isEmpty else { return }
        // 捕获列表只捕获 nonisolated(unsafe) 属性，不在 @Sendable 闭包中访问 self
        sessionQueue.async { [session, photoOutput] in
            session.beginConfiguration()
            session.sessionPreset = .photo
            if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
               let input = try? AVCaptureDeviceInput(device: device),
               session.canAddInput(input) {
                session.addInput(input)
            }
            if session.canAddOutput(photoOutput) {
                session.addOutput(photoOutput)
            }
            session.commitConfiguration()
        }
    }

    // MARK: - 拍摄

    func capturePhoto() {
        // 注意：与 sessionQueue 上的配置存在轻微竞态窗口（运行时健壮性事项，
        // 非编译问题），阶段一接受；真机验证时观察是否需要串行化（见
        // Docs/device-verification-checklist.md）。delegate: self 保持主线程直调，
        // 移入 @Sendable 闭包会因捕获非 Sendable 的 self 导致编译失败。
        guard session.isRunning else { return }
        let settings = AVCapturePhotoSettings()
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    /// 委托回调在 AVCapturePhotoOutput 的任意队列执行 → 切回主线程再回调 UI
    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        guard error == nil, let data = photo.fileDataRepresentation() else { return }
        Task { @MainActor in
            self.onCapture?(data)
        }
    }

    // MARK: - 权限被拒

    private func showPermissionDenied() {
        let label = UILabel()
        label.text = NSLocalizedString("capture.permissionDenied", comment: "")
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
