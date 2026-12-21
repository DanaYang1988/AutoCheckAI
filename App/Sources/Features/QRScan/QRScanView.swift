import PhotosUI
import SwiftUI
import SwiftData

/// 扫码页：拍照式识别（对准条码 → 点击快门 → Vision 解码），
/// 取代 AVCaptureMetadataOutput 直播扫描（真机不派发结果，见 BarcodeScanner 注释）。
/// 识别成功 → 显示零件名称和对应型号（协议第 6 条）→ 自动进入对应零件检测程序。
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
    /// 已识别但未匹配零件库的内容（显示原始内容与码制类型，证明识别链路工作）
    @State private var rawScan: (content: String, typeName: String)?

    @State private var captureTrigger = 0
    @State private var focusPoint: CGPoint?
    @State private var zoomFactor: CGFloat = 1
    @State private var pickerItem: PhotosPickerItem?

    var body: some View {
        ZStack {
            #if targetEnvironment(simulator)
            simulatorInput
            #else
            CameraView(
                captureTrigger: $captureTrigger,
                focusPoint: $focusPoint,
                zoomFactor: $zoomFactor,
                onCapture: handlePhoto
            )
            #endif

            scanFrame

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
                    .padding(.bottom, 16)
                } else if let raw = rawScan {
                    // 识别成功但零件库未匹配：黄色面板显示原始内容+码制类型，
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
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(AppTheme.review)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 16))
                    .padding(.bottom, 16)
                } else if let statusKey {
                    Text(LocalizedStringKey(statusKey))
                        .font(.subheadline.bold())
                        .foregroundStyle(statusKey == "qr.matched" ? AppTheme.ok : AppTheme.ng)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.92), in: Capsule())
                        .padding(.bottom, 16)
                } else {
                    Text("qr.scanHint")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.5), in: Capsule())
                        .padding(.bottom, 16)
                }

                #if !targetEnvironment(simulator)
                HStack {
                    // 相册选码图（测试码图/已有条码照片）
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
                    .onChange(of: pickerItem) { _, newItem in
                        guard let newItem else { return }
                        Task {
                            if let data = try? await newItem.loadTransferable(type: Data.self) {
                                await MainActor.run { handlePhoto(data) }
                            }
                        }
                    }

                    Spacer()

                    Button {
                        captureTrigger += 1
                    } label: {
                        VStack(spacing: 2) {
                            Circle()
                                .strokeBorder(.white, lineWidth: 4)
                                .frame(width: 72, height: 72)
                                .overlay(Circle().fill(.white).padding(6))
                                .overlay {
                                    Image(systemName: "barcode.viewfinder")
                                        .font(.system(size: 24, weight: .bold))
                                        .foregroundStyle(AppTheme.primaryDark)
                                }
                            Text("qr.scanShutter")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Color.clear.frame(width: 64, height: 44)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                #endif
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

    // MARK: - 模拟器：手动输入兜底 + 选码图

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
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label("capture.importPhoto", systemImage: "photo.on.rectangle")
            }
            .onChange(of: pickerItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        await MainActor.run { handlePhoto(data) }
                    }
                }
            }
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

    // MARK: - 拍照识别

    private func handlePhoto(_ data: Data) {
        guard let image = UIImage(data: data)?.normalizedOrientation() else {
            statusKey = "error.imageProcessing"
            return
        }
        let results = BarcodeScanner.decode(image: image)
        guard let first = results.first else {
            statusKey = "qr.notDetected"
            return
        }
        handleScan(first.content, typeName: first.symbologyName)
    }

    // MARK: - 扫码处理

    private func handleScan(_ content: String, typeName: String) {
        guard content != lastContent else { return } // 同一内容重复回调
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
