import AVFoundation
import SwiftUI
import SwiftData
import UIKit

/// 扫码页：相机实时扫码（模拟器降级为手动输入零件号）。
/// 识别成功 → 自动匹配车型+零件 → 回调进入检测流程（协议：扫码自动调用对应零件检测程序）。
struct QRScanView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var allParts: [PartEntity]

    /// 识别成功回调（车型代号 + 零件号）
    let onMatched: (String, String) -> Void

    @State private var knownParts: [String: String] = [:]
    @State private var lastContent: String?
    @State private var statusKey: String?
    @State private var manualInput = ""
    /// 扫码成功信息（协议第 6 条：扫描二维码能显示零件名称和对应型号）
    @State private var matchedInfo: (partID: String, name: String, modelCode: String)?
    /// 已识别但未匹配零件库的内容（显示原始内容与条码类型，证明识别链路工作）
    @State private var rawScan: (content: String, typeName: String)?

    var body: some View {
        ZStack {
            #if targetEnvironment(simulator)
            simulatorInput
            #else
            QRScanRepresentable(onScan: handleScan)
            scanFrame
            #endif

            VStack {
                Spacer()
                if let info = matchedInfo {
                    // 扫码成功：显示零件名称 + 对应型号（协议第 6 条），随后自动进入检测程序
                    VStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                            Text("\(info.name)（\(info.partID)）")
                                .font(.headline)
                        }
                        Text("qr.scanModel \(info.modelCode)")
                            .font(.subheadline)
                        Text("qr.autoEntering")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(AppTheme.ok)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 16))
                    .padding(.bottom, 24)
                } else if let raw = rawScan {
                    // 识别成功但零件库未匹配：黄色面板显示原始内容+条码类型，
                    // 证明扫码链路工作（协议格式：内容应为零件号或 JSON）
                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "barcode.viewfinder")
                            Text("qr.rawRecognized \(raw.typeName)")
                                .font(.headline)
                        }
                        Text(raw.content)
                            .font(.subheadline.monospaced())
                            .lineLimit(2)
                        Text("qr.rawHint")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(AppTheme.review)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 16))
                    .padding(.bottom, 24)
                } else if let statusKey {
                    Text(LocalizedStringKey(statusKey))
                        .font(.subheadline.bold())
                        .foregroundStyle(statusKey == "qr.matched" ? AppTheme.ok : AppTheme.ng)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.92), in: Capsule())
                        .padding(.bottom, 24)
                } else {
                    Text("qr.scanHint")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.5), in: Capsule())
                        .padding(.bottom, 24)
                }
            }
        }
        .themeBackground()
        .navigationTitle("qr.scanTitle")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // 零件库 → 零件号映射（partIDRaw → 所属车型代号）
            var map: [String: String] = [:]
            for part in allParts {
                if map[part.partIDRaw] == nil, let model = part.vehicleModels.first?.code {
                    map[part.partIDRaw] = model
                }
            }
            knownParts = map
        }
    }

    // MARK: - 模拟器：手动输入兜底

    private var simulatorInput: some View {
        VStack(spacing: 16) {
            Text("qr.simulatorHint")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField("qr.simulatorPlaceholder", text: $manualInput)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 320)
            Button("qr.simulateScan") {
                handleScan(manualInput, typeName: "manual")
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .frame(maxWidth: 320)
        }
        .padding()
    }

    // MARK: - 取景框

    private var scanFrame: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height) * 0.6
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(AppTheme.review, lineWidth: 3)
                .frame(width: side, height: side)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .allowsHitTesting(false)
    }

    // MARK: - 扫码处理

    private func handleScan(_ content: String, typeName: String) {
        guard content != lastContent else { return } // 同一帧重复回调
        lastContent = content
        switch QRCodeParser.parse(content, knownParts: knownParts) {
        case .matched(let modelCode, let partID):
            statusKey = "qr.matched"
            rawScan = nil
            // 协议第 6 条：显示零件名称和对应型号，短暂展示后自动调用对应零件检测程序
            let name = allParts.first { $0.partIDRaw == partID }?.nameZh ?? partID
            matchedInfo = (partID: partID, name: name, modelCode: modelCode)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                onMatched(modelCode, partID)
            }
        case .unknownPart:
            statusKey = "qr.unknown"
            rawScan = (content: content, typeName: typeName)
            matchedInfo = nil
        case .invalid:
            statusKey = "qr.invalid"
            rawScan = nil
        case .modelMismatch:
            statusKey = "qr.mismatch"
            rawScan = nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            statusKey = nil
            rawScan = nil
            lastContent = nil
        }
    }
}

/// UIKit 扫码控制器薄壳（会话逻辑在 QRScanService）
struct QRScanRepresentable: UIViewControllerRepresentable {
    let onScan: (String, String) -> Void

    func makeUIViewController(context: Context) -> QRScanViewController {
        let controller = QRScanViewController()
        controller.onScan = onScan
        return controller
    }

    func updateUIViewController(_ uiViewController: QRScanViewController, context: Context) {
        uiViewController.onScan = onScan
    }
}

final class QRScanViewController: UIViewController {
    private let service = QRScanService()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var isStarted = false
    var onScan: ((String, String) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        // 方向同步：预览层 + 元数据连接方向跟随界面（与相机页同一修复）；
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
        if !isStarted, QRScanService.authorizationStatus == .authorized {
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
        // 布局尺寸变化 = 旋转已发生：兜底再同步一次
        syncOrientation()
    }

    @objc private func deviceOrientationChanged() {
        syncOrientation()
    }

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
    }

    private func setup() async {
        guard QRScanService.isBackCameraAvailable else {
            showMessage(NSLocalizedString("camera.unavailable", comment: ""))
            return
        }
        switch QRScanService.authorizationStatus {
        case .authorized:
            configureAndStart()
        case .notDetermined:
            if await QRScanService.requestAccess() {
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
            service.onScan = { [weak self] content, typeName in
                self?.onScan?(content, typeName)
            }
            service.start()
            isStarted = true
            // 预览层创建后补首次方向同步（同相机页：启动即横屏场景的方向修正）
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
    }
}
