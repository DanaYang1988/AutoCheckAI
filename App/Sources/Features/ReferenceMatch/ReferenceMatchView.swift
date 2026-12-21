import PhotosUI
import SwiftUI
import SwiftData
import Vision

/// 轮廓比对检测（主流程，零训练真实算法）：
/// 1) 录入样张：为每个零件拍摄/导入标准样件照（不同零件不同照片，可查看/覆盖/删除）
/// 2) 现场检测：拍摄检测件 → 轮廓比对 → 相似度判定 + 轮廓叠加图
/// 无需车型选择——标准样件与检测件直接比对，判定错漏装/相似件差异。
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

    private var selectedPart: PartEntity? {
        parts.first { $0.partIDRaw == selectedPartID }
    }

    private var selectedSample: ReferenceSampleEntity? {
        guard let selectedPartID else { return nil }
        return samples.first { $0.partIDRaw == selectedPartID }
    }

    var body: some View {
        VStack(spacing: 12) {
            // 模式切换
            Picker("", selection: $mode) {
                Text("reference.match.detect").tag(Mode.detect)
                Text("reference.match.record").tag(Mode.recordSample)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            // 零件选择（每个零件独立样张——样张录入要明确：不同零件不同照片）
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(parts) { part in
                        partChip(part)
                    }
                }
                .padding(.horizontal)
            }

            // 流程提示（按模式与样张状态）
            promptArea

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

            // 结果面板
            if let result = matchResult {
                resultPanel(result)
            } else if let errorMessageKey {
                Text(LocalizedStringKey(errorMessageKey))
                    .font(.caption)
                    .foregroundStyle(AppTheme.ng)
            }

            // 快门 + 相册导入（检测件同样支持相册导入）
            #if !targetEnvironment(simulator)
            HStack(spacing: 12) {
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
                            await MainActor.run { handleCapture(data) }
                        }
                    }
                }

                Button {
                    captureTrigger += 1
                } label: {
                    Text(mode == .recordSample ? "reference.match.record" : "reference.match.shoot")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(PrimaryActionButtonStyle())
                .disabled(selectedPartID == nil)
            }
            .padding(.horizontal)
            #endif
        }
        .themeBackground()
        .navigationTitle("reference.match.title")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // 默认选中第一个零件——避免按钮因未选零件被禁用（真机反馈点不动）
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

    // MARK: - 零件片（含样张状态）

    private func partChip(_ part: PartEntity) -> some View {
        let isSelected = selectedPartID == part.partIDRaw
        let hasSample = samples.contains { $0.partIDRaw == part.partIDRaw }
        return Button {
            selectedPartID = part.partIDRaw
            matchResult = nil
            errorMessageKey = nil
        } label: {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    Text(part.partIDRaw)
                        .font(.caption.bold())
                    Image(systemName: hasSample ? "checkmark.circle.fill" : "circle")
                        .font(.caption)
                        .foregroundStyle(hasSample ? AppTheme.ok : .secondary)
                }
                Text(part.nameZh)
                    .font(.caption2)
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? .white : AppTheme.primaryDark)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(isSelected ? AppTheme.primary : AppTheme.primaryLight, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isSelected ? AppTheme.primary : AppTheme.cardBorder, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 流程提示 + 样张管理（查看/覆盖/删除）

    @ViewBuilder
    private var promptArea: some View {
        VStack(spacing: 8) {
            if let part = selectedPart {
                Text(LocalizedStringKey(
                    mode == .recordSample ? "reference.match.recordPrompt \(part.nameZh)" : "reference.match.detectPrompt \(part.nameZh)"
                ))
                .font(.subheadline.bold())
                .foregroundStyle(AppTheme.primaryDark)

                if mode == .recordSample, let sample = selectedSample {
                    // 样张管理：已录入 → 显示时间 + 覆盖提示 + 删除
                    HStack(spacing: 14) {
                        Label {
                            Text("reference.match.sampleRecorded \(sample.createdAt.formatted(date: .abbreviated, time: .shortened))")
                        } icon: {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(AppTheme.ok)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        Button(role: .destructive) {
                            deleteSample()
                        } label: {
                            Label("reference.match.deleteSample", systemImage: "trash")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.ng)
                    }
                }
            } else {
                Text("reference.match.selectPartHint")
                    .font(.caption)
                    .foregroundStyle(AppTheme.ng)
            }

            if mode == .detect, selectedPartID != nil, selectedSample == nil {
                Text("reference.match.noSample")
                    .font(.caption.bold())
                    .foregroundStyle(AppTheme.demo)
            }
        }
        .padding(.horizontal)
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
            // 同零件已有样张则替换（样张唯一，重新录入即覆盖）
            if let existing = samples.first(where: { $0.partIDRaw == partID }) {
                ReferenceSampleStore.shared.deleteImage(relativePath: existing.imageRelativePath)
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

    /// 删除当前选中零件的样张（样张管理：可删可增）
    private func deleteSample() {
        guard let selectedPartID, let sample = samples.first(where: { $0.partIDRaw == selectedPartID }) else { return }
        ReferenceSampleStore.shared.deleteImage(relativePath: sample.imageRelativePath)
        modelContext.delete(sample)
        try? modelContext.save()
        matchResult = nil
        errorMessageKey = nil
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
            .frame(height: 160)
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
