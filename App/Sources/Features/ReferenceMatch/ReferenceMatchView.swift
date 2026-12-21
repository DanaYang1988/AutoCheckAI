import PhotosUI
import SwiftUI
import SwiftData
import Vision

/// 轮廓比对检测（零训练真实算法）：
/// 1) 为零件录入标准样张（拍照 → 存图 + 提取轮廓点）
/// 2) 现场检测：拍照 → 轮廓比对 → 相似度判定 + 轮廓叠加图
struct ReferenceMatchView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PartEntity.partIDRaw) private var parts: [PartEntity]
    @Query private var samples: [ReferenceSampleEntity]

    @State private var selectedPartID: String?
    @State private var captureTrigger = 0
    @State private var focusPoint: CGPoint?
    @State private var zoomFactor: CGFloat = 1
    @State private var mode: Mode = .detect
    @State private var matchResult: MatchOutcome?
    @State private var errorMessageKey: String?
    @State private var lastImage: UIImage?

    enum Mode { case recordSample, detect }

    private var hasSample: Bool {
        guard let selectedPartID else { return false }
        return samples.contains { $0.partIDRaw == selectedPartID }
    }

    var body: some View {
        VStack(spacing: 12) {
            // 零件选择 + 模式
            HStack(spacing: 10) {
                Menu {
                    ForEach(parts) { part in
                        Button(part.nameZh + " (\(part.partIDRaw))") {
                            selectedPartID = part.partIDRaw
                            matchResult = nil
                        }
                    }
                } label: {
                    Text(selectedPartID ?? "collection.partPlaceholder")
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(AppTheme.primaryLight, in: Capsule())
                }
                Picker("", selection: $mode) {
                    Text("reference.match.detect").tag(Mode.detect)
                    Text("reference.match.record").tag(Mode.recordSample)
                }
                .pickerStyle(.segmented)
            }
            .padding(.horizontal)

            // 相机区（真机）/ 模拟器选图
            #if targetEnvironment(simulator)
            simulatorCapture
            #else
            ZStack {
                CameraView(
                    captureTrigger: $captureTrigger,
                    focusPoint: $focusPoint,
                    zoomFactor: $zoomFactor,
                    onCapture: handleCapture,
                    onError: { errorMessageKey = "error.imageProcessing" }
                )
            }
            #endif

            // 状态区
            if let result = matchResult {
                resultPanel(result)
            } else if let errorMessageKey {
                Text(LocalizedStringKey(errorMessageKey))
                    .font(.caption)
                    .foregroundStyle(AppTheme.ng)
            } else if mode == .recordSample {
                Text("reference.match.recordHint")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !hasSample {
                Text("reference.match.noSample")
                    .font(.caption.bold())
                    .foregroundStyle(AppTheme.demo)
            }

            // 未选零件时的明确指引（配合按钮禁用态，避免"点不动"的困惑）
            if selectedPartID == nil {
                Text("reference.match.selectPartHint")
                    .font(.caption)
                    .foregroundStyle(AppTheme.ng)
            }

            // 快门
            #if !targetEnvironment(simulator)
            Button {
                captureTrigger += 1
            } label: {
                Text(mode == .recordSample ? "reference.match.record" : "reference.match.shoot")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(PrimaryActionButtonStyle())
            .padding(.horizontal)
            .disabled(selectedPartID == nil)

            // 学习入口：录样张模式支持从相册导入标准照（已有照片直接"教"App 认零件）
            if mode == .recordSample {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("reference.match.importSample", systemImage: "photo.on.rectangle")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(SecondaryActionButtonStyle())
                .padding(.horizontal)
                .disabled(selectedPartID == nil)
                .onChange(of: pickerItem) { _, newItem in
                    guard let newItem else { return }
                    Task {
                        if let data = try? await newItem.loadTransferable(type: Data.self) {
                            await MainActor.run { handleCapture(data) }
                        }
                    }
                }
            }
            #endif
        }
        .themeBackground()
        .navigationTitle("reference.match.title")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // 默认选中第一个零件——避免"录入样张"按钮因未选零件被禁用（真机反馈点不动）
            if selectedPartID == nil, let first = parts.first {
                selectedPartID = first.partIDRaw
            }
        }
        .alert("error.title", isPresented: Binding(
            get: { errorMessageKey != nil },
            set: { if !$0 { errorMessageKey = nil } }
        )) {
            Button("common.ok", role: .cancel) { errorMessageKey = nil }
        } message: {
            if let key = errorMessageKey {
                Text(LocalizedStringKey(key))
            }
        }
    }

    // MARK: - 模拟器兜底

    @State private var pickerItem: PhotosPickerItem?
    private var simulatorCapture: some View {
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

    // MARK: - 处理

    private func handleCapture(_ data: Data) {
        guard let selectedPartID else {
            errorMessageKey = "reference.match.noPart"
            return
        }
        guard let image = UIImage(data: data)?.normalizedOrientation() else {
            errorMessageKey = "error.imageProcessing"
            return
        }
        lastImage = image
        do {
            guard let pixelBuffer = Self.pixelBuffer(from: image) else {
                errorMessageKey = "error.imageProcessing"
                return
            }
            // 同步轮廓提取（Vision perform 为同步 API，避免跨 async 边界的 Sendable 问题）
            let points = try ReferenceMatchService.extractContourPoints(from: pixelBuffer)
            if mode == .recordSample {
                recordSample(partID: selectedPartID, imageData: data, points: points)
            } else {
                runDetection(partID: selectedPartID, imageData: data, points: points)
            }
        } catch {
            errorMessageKey = "reference.match.noContour"
        }
    }

    private func recordSample(partID: String, imageData: Data, points: [CGPoint]) {
        do {
            let path = try ReferenceSampleStore.shared.saveImage(imageData)
            // 同零件已有样张则替换（样张唯一）
            if let existing = samples.first(where: { $0.partIDRaw == partID }) {
                modelContext.delete(existing)
            }
            let entity = ReferenceSampleEntity(
                sampleID: "REF-\(partID)",
                partIDRaw: partID,
                imageRelativePath: path,
                contourPointsJSON: ReferenceMatchService.encodePoints(points)
            )
            modelContext.insert(entity)
            try modelContext.save()
            errorMessageKey = nil
            matchResult = MatchOutcome(similarity: 1.0, verdict: .ok, detectionPoints: points, referencePoints: points)
        } catch {
            errorMessageKey = "error.saveFailed"
        }
    }

    private func runDetection(partID: String, imageData: Data, points: [CGPoint]) {
        guard let sample = samples.first(where: { $0.partIDRaw == partID }) else {
            errorMessageKey = "reference.match.noSample"
            return
        }
        let referencePoints = ReferenceMatchService.decodePoints(sample.contourPointsJSON)
        guard referencePoints.count >= 3 else {
            errorMessageKey = "reference.match.noContour"
            return
        }
        let outcome = ReferenceMatchService.match(detectionPoints: points, referencePoints: referencePoints)
        matchResult = MatchOutcome(
            similarity: outcome.similarity,
            verdict: outcome.verdict,
            detectionPoints: points,
            referencePoints: referencePoints
        )
    }

    // MARK: - 结果面板

    struct MatchOutcome {
        var similarity: Double
        var verdict: ReferenceMatchVerdict
        var detectionPoints: [CGPoint]
        var referencePoints: [CGPoint]
    }

    @ViewBuilder
    private func resultPanel(_ result: MatchOutcome) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 14) {
                Text("reference.match.similarity \(Int(result.similarity * 100))")
                    .font(.title3.bold())
                    .foregroundStyle(AppTheme.primaryDark)
                Text(LocalizedStringKey(verdictKey(result.verdict)))
                    .font(.subheadline.bold())
                    .statusBadge(verdictColor(result.verdict))
            }
            // 轮廓叠加图（绿=样张轮廓，黄=现场轮廓）
            Canvas { context, size in
                drawContour(result.referencePoints, in: context, size: size, color: AppTheme.ok)
                drawContour(result.detectionPoints, in: context, size: size, color: AppTheme.review)
            }
            .frame(height: 220)
            .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
            Text("reference.match.legend")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func drawContour(_ points: [CGPoint], in context: GraphicsContext, size: CGSize, color: Color) {
        guard points.count >= 2 else { return }
        var path = Path()
        let scale = min(size.width, size.height)
        path.move(to: CGPoint(x: points[0].x * scale, y: points[0].y * scale))
        for point in points.dropFirst() {
            path.addLine(to: CGPoint(x: point.x * scale, y: point.y * scale))
        }
        path.closeSubpath()
        context.stroke(path, with: .color(color), lineWidth: 2.5)
    }

    private func verdictKey(_ verdict: ReferenceMatchVerdict) -> String {
        switch verdict {
        case .ok: "verdict.ok"
        case .review: "verdict.review"
        case .ng: "verdict.ng"
        }
    }

    private func verdictColor(_ verdict: ReferenceMatchVerdict) -> Color {
        switch verdict {
        case .ok: AppTheme.ok
        case .review: AppTheme.review
        case .ng: AppTheme.ng
        }
    }

    /// UIImage → CVPixelBuffer（Vision 输入）
    private static func pixelBuffer(from image: UIImage) -> CVPixelBuffer? {
        guard let cgImage = image.cgImage else { return nil }
        return ImageUtils.pixelBuffer(from: cgImage, width: 640, height: 640)
    }
}
