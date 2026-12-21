import AVFoundation
import Foundation
import UIKit

extension AVCaptureMetadataOutput: @unchecked Sendable {}

/// 二维码扫描服务（独立于 CameraService：使用 AVCaptureMetadataOutput 流式识别，
/// 不需要拍照）。Vision 的 VNDetectBarcodesRequest 需要逐帧图像，
/// 元数据输出是系统级扫码方案，更省电且免训练。
@MainActor
final class QRScanService: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    private let sessionQueue = DispatchQueue(label: "autocheck.qr.session")
    private let session = AVCaptureSession()
    private let metadataOutput = AVCaptureMetadataOutput()
    private var isConfigured = false

    /// 扫码回调（主线程，内容 + 条码类型名）
    var onScan: ((_ content: String, _ typeName: String) -> Void)?

    static var isBackCameraAvailable: Bool {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
    }

    static var authorizationStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    static func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    func makePreviewLayer() -> AVCaptureVideoPreviewLayer {
        let layer = AVCaptureVideoPreviewLayer(session: session)
        // 完整显示（见 CameraService 注释：归一化坐标与取景画面 1:1 对应）
        layer.videoGravity = .resizeAspect
        return layer
    }

    func configure() throws {
        guard !isConfigured else { return }
        guard Self.isBackCameraAvailable,
              let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else {
            throw CameraServiceError.deviceUnsupported
        }
        // 连续自动对焦 + 自动曝光：近距扫码不配对焦会画面模糊读不出（真机反馈根因之一）
        try? device.lockForConfiguration()
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        device.unlockForConfiguration()
        sessionQueue.async { [session, metadataOutput] in
            session.beginConfiguration()
            if session.canAddInput(input), session.canAddOutput(metadataOutput) {
                session.addInput(input)
                session.addOutput(metadataOutput)
                // 扫码对分辨率不敏感，photo 预设与相机页取景一致（4:3），便于对框
                session.sessionPreset = .photo
                // 二维码 + 常用工业条形码（协议第 6 条二维码识别 + 用户要求增条形码）
                metadataOutput.metadataObjectTypes = [
                    .qr, .aztec, .pdf417, .dataMatrix,
                    .code128, .code39, .code93,
                    .ean8, .ean13, .upce, .itf14, .interleaved2of5
                ]
                // ⚠️ 代理注册（真机"扫不出"根因）：不调用 setMetadataObjectsDelegate
                // 则 metadataOutput 不派发任何识别结果，回调永远不会触发
                metadataOutput.setMetadataObjectsDelegate(self, queue: .main)
                session.commitConfiguration()
            } else {
                session.commitConfiguration()
            }
        }
        isConfigured = true
    }

    /// 元数据连接方向与界面方向对齐：1D 条形码（code128/ean13 等）对帧方向敏感，
    /// 连接方向错位会导致横排条码读不出——与预览层方向同步更新（真机反馈根因之二）。
    /// iOS 17 videoRotationAngle 角度直给，与相机页同一套映射。
    func setVideoRotationAngle(_ angle: CGFloat) {
        sessionQueue.async { [metadataOutput] in
            if let connection = metadataOutput.connection(with: .metadata),
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }
    }

    func start() {
        sessionQueue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    /// 委托回调在任意队列 → 跳回主线程
    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let content = object.stringValue else { return }
        let typeName = object.type.displayName
        Task { @MainActor in
            self.onScan?(content, typeName)
        }
    }
}

extension AVMetadataObject.ObjectType {
    /// 条码类型显示名（协议/技术术语，不本地化）
    var displayName: String {
        switch self {
        case .qr: "QR 二维码"
        case .ean13: "EAN-13"
        case .ean8: "EAN-8"
        case .upce: "UPC-E"
        case .code128: "Code128"
        case .code39: "Code39"
        case .code93: "Code93"
        case .itf14: "ITF-14"
        case .interleaved2of5: "Interleaved2of5"
        case .dataMatrix: "DataMatrix"
        case .pdf417: "PDF417"
        case .aztec: "Aztec"
        default: rawValue
        }
    }
}
