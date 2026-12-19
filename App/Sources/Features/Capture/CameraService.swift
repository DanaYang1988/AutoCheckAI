import AVFoundation
import Foundation
import UIKit
import AutoCheckCore

// AVFoundation 对象仅在本服务的 sessionQueue 串行队列使用（单一队列访问 = 事实线程安全），
// SDK 未声明 Sendable，以 @unchecked 声明换取 @Sendable 闭包中按值捕获（Apple 官方示例同款做法）。
extension AVCaptureSession: @unchecked Sendable {}
extension AVCapturePhotoOutput: @unchecked Sendable {}
extension AVCaptureDevice: @unchecked Sendable {}

/// 相机服务错误。
enum CameraServiceError: Error, Equatable {
    /// 设备不支持（无后置摄像头/模拟器）
    case deviceUnsupported
    /// 权限未授予
    case notAuthorized
    /// 会话配置失败
    case configurationFailed
    /// 拍摄失败（delegate 返回错误）
    case captureFailed
}

/// 图像采集独立服务：AVFoundation 全部逻辑封装于此，SwiftUI 页面不得直接操作相机。
/// 职责：实时预览、拍照（async/await）、对焦与曝光（自动 + 手动点击）、变焦（原图/特写）、
/// 权限与设备可用性、分辨率门（拍摄质量检测的第一道防线）。
@MainActor
final class CameraService: NSObject, AVCapturePhotoCaptureDelegate {
    /// 质量门最低分辨率（长边 1280 / 短边 720）。过低分辨率无法支撑零件识别，直接拒绝。
    static let minimumWidth = 1280
    static let minimumHeight = 720

    private let sessionQueue = DispatchQueue(label: "autocheck.camera.session")
    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var isConfigured = false

    /// 拍摄续体：delegate 回调后恢复 async 调用方
    private var captureContinuation: CheckedContinuation<Data, Error>?

    // MARK: - 设备与权限

    /// 是否有可用后置摄像头（模拟器返回 false）
    static var isBackCameraAvailable: Bool {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
    }

    static var authorizationStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    static func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    /// 分辨率门（拍摄质量检测第一道防线，App 层策略；Core 质量门保持冻结）
    static func resolutionIsSufficient(pixels: any PixelAccess) -> Bool {
        pixels.width >= minimumWidth && pixels.height >= minimumHeight
    }

    // MARK: - 预览与会话

    func makePreviewLayer() -> AVCaptureVideoPreviewLayer {
        let layer = AVCaptureVideoPreviewLayer(session: session)
        // resizeAspect（完整显示、上下留边）而非 aspectFill（裁切放大）：
        // 归一化坐标与取景画面严格 1:1 对应——引导框/检测框/扫码区域才与
        // 实际拍到的照片一致（aspectFill 会把画面边缘裁掉导致"视野不对"）
        layer.videoGravity = .resizeAspect
        return layer
    }

    /// 配置会话（MainActor 调用一次）：后置广角 + 照片输出 + 连续自动对焦/曝光
    func configure() throws {
        guard !isConfigured else { return }
        guard Self.isBackCameraAvailable else {
            throw CameraServiceError.deviceUnsupported
        }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw CameraServiceError.deviceUnsupported
        }
        do {
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()

            let input = try AVCaptureDeviceInput(device: device)
            sessionQueue.async { [session, photoOutput] in
                session.beginConfiguration()
                session.sessionPreset = .photo
                if session.canAddInput(input), session.canAddOutput(photoOutput) {
                    session.addInput(input)
                    session.addOutput(photoOutput)
                    session.commitConfiguration()
                } else {
                    session.commitConfiguration()
                }
            }
            self.device = device
            isConfigured = true
        } catch {
            throw CameraServiceError.configurationFailed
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

    // MARK: - 方向同步（真机"视野不对"根因修复）

    /// 预览层与拍摄连接方向须随界面方向更新，否则画面旋转错位、照片 EXIF 方向错误。
    /// 调用方（CameraViewController）在界面旋转时回调。
    func setVideoOrientation(_ orientation: AVCaptureVideoOrientation) {
        sessionQueue.async { [photoOutput] in
            if let connection = photoOutput.connection(with: .video), connection.isVideoOrientationSupported {
                connection.videoOrientation = orientation
            }
        }
    }

    // MARK: - 拍照（async/await，delegate 回调桥接）

    func capturePhoto() async throws -> Data {
        guard isConfigured else { throw CameraServiceError.configurationFailed }
        return try await withCheckedThrowingContinuation { continuation in
            captureContinuation = continuation
            let settings = AVCapturePhotoSettings()
            photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    /// delegate 回调在 AVCapturePhotoOutput 的任意队列 → 跳回 MainActor 恢复续体
    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        let captureError = error
        Task { @MainActor in
            guard let continuation = self.captureContinuation else { return }
            self.captureContinuation = nil
            if let data {
                continuation.resume(returning: data)
            } else {
                continuation.resume(throwing: captureError ?? CameraServiceError.captureFailed)
            }
        }
    }

    // MARK: - 手动点击对焦与曝光

    /// 点击取景画面指定位置对焦 + 测光（layer 坐标 → 设备坐标换算）
    func focusAndExpose(atViewPoint point: CGPoint, in layer: AVCaptureVideoPreviewLayer) {
        guard let device, device.isFocusPointOfInterestSupported else { return }
        do {
            let devicePoint = layer.captureDevicePointConverted(fromLayerPoint: point)
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.autoFocus) {
                device.focusMode = .autoFocus
                device.focusPointOfInterest = devicePoint
            }
            if device.isExposureModeSupported(.autoExpose) {
                device.exposureMode = .autoExpose
                device.exposurePointOfInterest = devicePoint
            }
            device.unlockForConfiguration()
        } catch {
            // 锁定失败忽略：自动对焦/曝光仍生效
        }
    }

    /// 手动曝光补偿（EV，-2...2）。工业现场光线特殊时的微调入口。
    func setExposureBias(_ bias: Float) {
        guard let device else { return }
        do {
            try device.lockForConfiguration()
            device.setExposureTargetBias(bias, completionHandler: nil)
            device.unlockForConfiguration()
        } catch {}
    }

    // MARK: - 变焦（原图 / 局部特写）

    /// 最大可用变焦（硬件上限）
    var maxZoomFactor: CGFloat { device?.activeFormat.videoMaxZoomFactor ?? 1 }

    /// 设置变焦倍率（1 = 原图；2 = 特写），钳制在 [1, min(硬件上限, 4)] 保证画质
    func setZoom(_ factor: CGFloat) {
        guard let device else { return }
        let clamped = min(max(factor, 1), min(maxZoomFactor, 4))
        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = clamped
            device.unlockForConfiguration()
        } catch {}
    }
}

extension AVCaptureVideoOrientation {
    /// 设备方向 → 拍摄方向。
    /// ⚠️ landscape 两个枚举方向定义**交叉**（UIDeviceOrientation.landscapeLeft =
    /// 主屏按钮在右；AVCaptureVideoOrientation.landscapeRight = 主屏按钮在右），
    /// 同名映射会把横屏预览转 180°（真机"视角是反的"根因，Apple AVCam 样例
    /// 用 rawValue 直接映射正是这个交叉关系）。
    /// faceUp/faceDown/unknown 返回 nil，调用方保持上次有效值。
    init?(deviceOrientation: UIDeviceOrientation) {
        switch deviceOrientation {
        case .portrait: self = .portrait
        case .portraitUpsideDown: self = .portraitUpsideDown
        case .landscapeLeft: self = .landscapeRight
        case .landscapeRight: self = .landscapeLeft
        default: return nil
        }
    }

    /// 界面方向 → 拍摄方向（SwiftUI 容器内更可靠，不受 faceUp/faceDown 干扰）。
    /// 与设备方向同规则：landscape 交叉映射。
    init?(interfaceOrientation: UIInterfaceOrientation) {
        switch interfaceOrientation {
        case .portrait: self = .portrait
        case .portraitUpsideDown: self = .portraitUpsideDown
        case .landscapeLeft: self = .landscapeRight
        case .landscapeRight: self = .landscapeLeft
        default: return nil
        }
    }
}
