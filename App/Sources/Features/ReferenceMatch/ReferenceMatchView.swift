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
    @State private var showTemplateEditor = false
    // 实时追踪状态（检测模式：实时显示模板 + 零件自动追踪匹配）
    enum LiveStatus { case idle, searching, matched, mismatched }
    @State private var liveStatus: LiveStatus = .idle
    @State private var liveMatchedFrames = 0
    @State private var liveTemplateImage: UIImage?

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
                    onError: { errorMessageKey = "error.imageProcessing" },
                    liveFrameHandler: { buffer in
                        // 视频队列 → 主线程（@State 更新）
                        Task { @MainActor in
                            handleLiveFrame(buffer)
                        }
                    }
                )
                if mode == .detect {
                    liveOverlay
                }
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
            loadLiveTemplateImage()
        }
        .onChange(of: selectedPartID) {
            loadLiveTemplateImage()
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
        .sheet(isPresented: $showTemplateEditor) {
            if let sample = selectedSample {
                NavigationStack {
                    TemplateEditView(sample: sample)
                }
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
                    // 样张管理：已录入 → 显示时间 + 模板编辑 + 删除
                    HStack(spacing: 14) {
                        Label {
                            Text("reference.match.sampleRecorded \(sample.createdAt.formatted(date: .abbreviated, time: .shortened))")
                        } icon: {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(AppTheme.ok)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        Button {
                            showTemplateEditor = true
                        } label: {
                            Label("template.edit.title", systemImage: "rectangle.dashed")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.primary)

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

    // MARK: - 实时追踪（检测模式）

    /// 实时帧处理：分割描边 → 与模板轮廓 Hu 相似度 → 匹配/不匹配状态；
    /// 连续稳定匹配（约 1 秒）自动拍照进入完整检测管线
    private func handleLiveFrame(_ pixelBuffer: CVPixelBuffer) {
        guard mode == .detect, let sample = selectedSample else { return }
        let referencePoints = ReferenceMatchService.decodePoints(sample.contourPointsJSON)
        guard referencePoints.count >= 8 else { return }
        guard let grid = ImageDiffEngine.luminanceGrid(from: pixelBuffer, size: 128),
              let outline = ObjectSegmenter.outline(
                fromGray: grid, width: 128, height: 128,
                thresholdOffset: Float(sample.thresholdOffset)
              ),
              outline.count >= 8 else {
            liveStatus = .searching
            liveMatchedFrames = 0
            return
        }
        let similarity = HuMoments(points: outline).similarity(to: HuMoments(points: referencePoints))
        if similarity >= 0.85 {
            liveStatus = .matched
            liveMatchedFrames += 1
            if liveMatchedFrames >= 4 {
                liveMatchedFrames = 0
                captureTrigger += 1  // 稳定匹配 → 自动拍照（完整检测+落库）
            }
        } else {
            liveStatus = .mismatched
            liveMatchedFrames = 0
        }
    }

    /// 检测模式实时叠加：模板卡片（样张+描边）+ 匹配状态横幅
    @ViewBuilder
    private var liveOverlay: some View {
        VStack {
            HStack {
                // 模板卡片：实时显示模板（缩略图 + 描边，描边映射到图片适配矩形内）
                if let image = liveTemplateImage {
                    VStack(spacing: 4) {
                        ZStack {
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(image.size, contentMode: .fit)
                                .frame(width: 96, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            GeometryReader { geo in
                                let fitted = fittedImageRect(imageSize: image.size, in: geo.size)
                                let mapped = unmapPoints(
                                    ReferenceMatchService.decodePoints(selectedSample?.contourPointsJSON ?? "[]"),
                                    image: image
                                )
                                if mapped.count >= 3 {
                                    Path { path in
                                        path.move(to: CGPoint(
                                            x: fitted.minX + mapped[0].x * fitted.width,
                                            y: fitted.minY + mapped[0].y * fitted.height
                                        ))
                                        for point in mapped.dropFirst() {
                                            path.addLine(to: CGPoint(
                                                x: fitted.minX + point.x * fitted.width,
                                                y: fitted.minY + point.y * fitted.height
                                            ))
                                        }
                                        path.closeSubpath()
                                    }
                                    .stroke(AppTheme.ok, lineWidth: 1.5)
                                }
                            }
                        }
                        .frame(width: 96, height: 96)
                        Text("live.template")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                    }
                    .padding(8)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                }
                Spacer()
            }

            Spacer()

            // 匹配状态横幅
            liveStatusBanner
                .padding(.bottom, 12)
        }
        .padding(12)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var liveStatusBanner: some View {
        switch liveStatus {
        case .idle:
            EmptyView()
        case .searching:
            Text("live.searching")
                .font(.subheadline.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.black.opacity(0.55), in: Capsule())
        case .matched:
            Text("live.matched")
                .font(.subheadline.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(AppTheme.ok, in: Capsule())
        case .mismatched:
            Text("live.mismatched")
                .font(.subheadline.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(AppTheme.ng, in: Capsule())
        }
    }

    /// 加载当前零件样张缩略图（实时模板卡片）
    private func loadLiveTemplateImage() {
        guard let sample = selectedSample else {
            liveTemplateImage = nil
            return
        }
        liveTemplateImage = UIImage(contentsOfFile: ReferenceSampleStore.shared.url(forRelativePath: sample.imageRelativePath).path)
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
            // 检测模式使用该零件模板的分割参数（阈值微调/最小孔面积——边缘与孔
            // 识别不准时可现场按零件调），录样张用默认参数
            let templateOffset = mode == .detect ? Float(selectedSample?.thresholdOffset ?? 0) : 0
            let templateMinHole = mode == .detect ? (selectedSample?.minHoleArea ?? HoleDetector.defaultMinHoleArea) : HoleDetector.defaultMinHoleArea
            // 同步轮廓提取（Vision perform 为同步 API，避免跨 async 边界的 Sendable 问题）
            let points = try ReferenceMatchService.extractContourPoints(from: pixelBuffer, thresholdOffset: templateOffset)
            // 孔特征主动识别（零件区域内被包围的背景连通域 = 孔）
            let holes: [HoleDetector.DetectedHole]
            if let grid = ImageDiffEngine.luminanceGrid(from: pixelBuffer, size: 128) {
                holes = HoleDetector.detect(
                    fromGray: grid, width: 128, height: 128,
                    minArea: templateMinHole, thresholdOffset: templateOffset
                )
            } else {
                holes = []
            }
            if mode == .recordSample {
                recordSample(partID: selectedPartID, imageData: data, points: points, holes: holes)
            } else {
                runDetection(partID: selectedPartID, imageData: data, points: points)
            }
        } catch {
            errorMessageKey = "reference.match.noContour"
        }
    }

    private func recordSample(partID: String, imageData: Data, points: [CGPoint], holes: [HoleDetector.DetectedHole]) {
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
                contourPointsJSON: ReferenceMatchService.encodePoints(points),
                holesJSON: ReferenceMatchService.encodeHoles(holes)
            )
            modelContext.insert(entity)
            try modelContext.save()
            errorMessageKey = nil
            // 参考设备工作流：录完样张直接进入模板编辑（框选检测区域+阈值+孔）
            showTemplateEditor = true
            let image = UIImage(data: imageData)?.normalizedOrientation()
            matchResult = MatchOutcome(
                outcome: ReferenceMatchOutcome(
                    score: 0, similarity: 1.0, contourSimilarity: 1.0, imageSimilarity: 1.0,
                    thresholdScore: 400, verdict: .ok, diffRegions: [],
                    holeComparison: HoleDetector.HoleComparison(templateCount: holes.count, detectionCount: holes.count, issues: [])
                ),
                detectionPoints: points,
                referencePoints: points,
                sampleImage: image,
                detectionImage: image,
                templateHoles: holes
            )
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
        guard let detectionImage = UIImage(data: imageData)?.normalizedOrientation(),
              let sampleImage = UIImage(contentsOfFile: ReferenceSampleStore.shared.url(forRelativePath: sample.imageRelativePath).path)?
                .normalizedOrientation() else {
            errorMessageKey = "error.imageProcessing"
            return
        }
        let templateHoles = ReferenceMatchService.decodeHoles(sample.holesJSON)
        let outcome = ReferenceMatchService.match(
            detectionImage: detectionImage,
            sampleImage: sampleImage,
            detectionPoints: points,
            referencePoints: referencePoints,
            regions: ReferenceMatchService.decodeRegions(sample.regionsJSON),
            thresholdScore: sample.thresholdScore,
            templateHoles: templateHoles,
            holeMinArea: sample.minHoleArea,
            thresholdOffset: sample.thresholdOffset
        )
        matchResult = MatchOutcome(
            outcome: outcome,
            detectionPoints: points,
            referencePoints: referencePoints,
            sampleImage: sampleImage,
            detectionImage: detectionImage,
            templateHoles: templateHoles
        )
    }

    // MARK: - 结果面板

    struct MatchOutcome {
        var outcome: ReferenceMatchOutcome
        var detectionPoints: [CGPoint]
        var referencePoints: [CGPoint]
        var sampleImage: UIImage?
        var detectionImage: UIImage?
        var templateHoles: [HoleDetector.DetectedHole]
    }

    @ViewBuilder
    private func resultPanel(_ result: MatchOutcome) -> some View {
        VStack(spacing: 10) {
            // 判定：差异分 / 阈值 + 裁决
            HStack(spacing: 14) {
                Text("reference.match.score \(Int(result.outcome.score))")
                    .font(.title3.bold())
                    .foregroundStyle(AppTheme.primaryDark)
                Text("reference.match.threshold \(result.outcome.thresholdScore)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(LocalizedStringKey(verdictKey(result.outcome.verdict)))
                    .font(.subheadline.bold())
                    .statusBadge(verdictColor(result.outcome.verdict))
            }

            // 双图对照：标准样张 | 检测件（描边叠加 + 孔标注 + 红框=差异标注位置）。
            // ⚠️ 描边/孔为 640 画布归一化坐标，叠加到照片前必须 letterbox 反变换
            // （此前直接绘制——非方形照片上描边偏移/压缩，"位置不对"根因之一）
            HStack(spacing: 12) {
                if let sampleImage = result.sampleImage {
                    comparisonImage(
                        sampleImage, label: "reference.match.sampleImage",
                        borderColor: AppTheme.ok, regions: [],
                        outline: unmapPoints(result.referencePoints, image: sampleImage), outlineColor: AppTheme.ok,
                        holeMarkers: holeMarkers(for: sampleImage, templateHoles: result.templateHoles, issues: [])
                    )
                }
                if let detectionImage = result.detectionImage {
                    comparisonImage(
                        detectionImage, label: "reference.match.detectionImage",
                        borderColor: AppTheme.review, regions: result.outcome.diffRegions,
                        outline: unmapPoints(result.detectionPoints, image: detectionImage), outlineColor: AppTheme.review,
                        holeMarkers: holeMarkers(for: detectionImage, templateHoles: result.templateHoles, issues: result.outcome.holeComparison.issues)
                    )
                }
            }
            .padding(.horizontal)

            // 分数明细 + 差异结论
            HStack(spacing: 16) {
                Text("reference.match.contourScore \(Int(result.outcome.contourSimilarity * 100))")
                Text("reference.match.imageScore \(Int(result.outcome.imageSimilarity * 100))")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if result.outcome.diffRegions.isEmpty {
                Label("reference.match.noDiff", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(AppTheme.ok)
            } else {
                Label("reference.match.diffRegions \(result.outcome.diffRegions.count)", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(AppTheme.ng)
            }

            // 孔特征比对（协议：开孔未开/多开孔/堵塞/偏移）
            if result.outcome.holeComparison.templateCount > 0 {
                holeSummary(result.outcome.holeComparison)
            }

            // 轮廓叠加图（绿=样张轮廓，黄=现场轮廓）
            Canvas { context, size in
                drawContour(result.referencePoints, in: context, size: size, color: AppTheme.ok)
                drawContour(result.detectionPoints, in: context, size: size, color: AppTheme.review)
            }
            .frame(height: 110)
            .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)

            // 判定规则（用户要求"有规则"）
            Text("reference.match.rule")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        }
    }

    /// 对照图卡片：图像以自身宽高比适配；轮廓描边（追踪轮廓）+ 孔标注（圆）
    /// 叠加在照片上，差异区域按归一化坐标精确映射红框
    private func comparisonImage(
        _ image: UIImage,
        label: LocalizedStringKey,
        borderColor: Color,
        regions: [CGRect],
        outline: [CGPoint],
        outlineColor: Color,
        holeMarkers: [(center: CGPoint, radius: Double, color: Color)]
    ) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(image.size, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                GeometryReader { geo in
                    // ⚠️ 叠加必须映射到图片的"实际适配矩形"内（fitted）——
                    // 此前直接按容器尺寸映射，非正方形照片上描边/孔/区域全部
                    // 拉伸错位（真机"模板比例拉伸与零件比例不匹配"根因）
                    let fitted = fittedImageRect(imageSize: image.size, in: geo.size)
                    // 轮廓描边（追踪轮廓，黄色/绿色多边形）
                    if outline.count >= 3 {
                        Path { path in
                            path.move(to: CGPoint(
                                x: fitted.minX + outline[0].x * fitted.width,
                                y: fitted.minY + outline[0].y * fitted.height
                            ))
                            for point in outline.dropFirst() {
                                path.addLine(to: CGPoint(
                                    x: fitted.minX + point.x * fitted.width,
                                    y: fitted.minY + point.y * fitted.height
                                ))
                            }
                            path.closeSubpath()
                        }
                        .stroke(outlineColor, lineWidth: 2)
                    }
                    // 特征标注（尺寸随实际特征半径，贴合零件比例；绿=模板位置；红=缺陷；橙=偏移）
                    ForEach(Array(holeMarkers.enumerated()), id: \.offset) { _, marker in
                        let diameter = max(10, min(CGFloat(marker.radius) * 2 * fitted.width, 56))
                        Circle()
                            .strokeBorder(marker.color, lineWidth: 2.5)
                            .frame(width: diameter, height: diameter)
                            .position(
                                x: fitted.minX + marker.center.x * fitted.width,
                                y: fitted.minY + marker.center.y * fitted.height
                            )
                    }
                    ForEach(Array(regions.enumerated()), id: \.offset) { _, region in
                        RoundedRectangle(cornerRadius: 2)
                            .strokeBorder(AppTheme.ng, lineWidth: 2.5)
                            .frame(
                                width: region.width * fitted.width,
                                height: region.height * fitted.height
                            )
                            .position(
                                x: fitted.minX + region.midX * fitted.width,
                                y: fitted.minY + region.midY * fitted.height
                            )
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(borderColor, lineWidth: 2)
            )
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    /// 图像在容器内等比例适配矩形（叠加标注的坐标基准）
    private func fittedImageRect(imageSize: CGSize, in size: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, size.width > 0, size.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let scale = min(size.width / imageSize.width, size.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// 描边点（画布归一化 → 原图归一化，letterbox 反变换）
    private func unmapPoints(_ points: [CGPoint], image: UIImage) -> [CGPoint] {
        guard let cg = image.cgImage, !points.isEmpty else { return points }
        let geometry = ImageUtils.letterbox(
            imageWidth: cg.width, imageHeight: cg.height, targetWidth: 640, targetHeight: 640
        )
        return points.map { p in
            CGPoint(
                x: max(min((p.x * 640 - geometry.dx) / geometry.scale / CGFloat(cg.width), 1), 0),
                y: max(min((p.y * 640 - geometry.dy) / geometry.scale / CGFloat(cg.height), 1), 0)
            )
        }
    }

    /// 特征标注（模板特征画布坐标 → 原图坐标；尺寸随半径；缺陷按类型着色）
    private func holeMarkers(
        for image: UIImage,
        templateHoles: [HoleDetector.DetectedHole],
        issues: [HoleDetector.HoleIssue]
    ) -> [(center: CGPoint, radius: Double, color: Color)] {
        guard let cg = image.cgImage else { return [] }
        let geometry = ImageUtils.letterbox(
            imageWidth: cg.width, imageHeight: cg.height, targetWidth: 640, targetHeight: 640
        )
        func unmap(_ p: CGPoint) -> CGPoint {
            CGPoint(
                x: max(min((p.x * 640 - geometry.dx) / geometry.scale / CGFloat(cg.width), 1), 0),
                y: max(min((p.y * 640 - geometry.dy) / geometry.scale / CGFloat(cg.height), 1), 0)
            )
        }
        // 半径：画布归一化半径 → 原图归一化（x 方向缩放一致）
        let radiusScale = 640.0 / geometry.scale / Double(cg.width)
        var markers: [(CGPoint, Double, Color)] = templateHoles.map {
            (unmap($0.center), $0.radius * radiusScale, $0.kind == .stud ? .blue : AppTheme.ok)
        }
        for issue in issues {
            switch issue {
            case .missing(let hole), .extra(let hole):
                markers.append((unmap(hole.center), hole.radius * radiusScale, AppTheme.ng))
            case .blocked(let template, _):
                markers.append((unmap(template.center), template.radius * radiusScale, AppTheme.ng))
            case .offset(let template, _, _):
                markers.append((unmap(template.center), template.radius * radiusScale, AppTheme.review))
            }
        }
        return markers
    }

    /// 孔特征比对摘要行
    @ViewBuilder
    private func holeSummary(_ comparison: HoleDetector.HoleComparison) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 12) {
                Text("reference.match.holesCount \(comparison.templateCount) \(comparison.detectionCount)")
                    .font(.caption.bold())
                    .foregroundStyle(AppTheme.primaryDark)
                let counts = holeIssueCounts(comparison)
                if counts.missing > 0 {
                    Text("reference.match.holeMissing \(counts.missing)")
                }
                if counts.extra > 0 {
                    Text("reference.match.holeExtra \(counts.extra)")
                }
                if counts.blocked > 0 {
                    Text("reference.match.holeBlocked \(counts.blocked)")
                }
                if counts.offset > 0 {
                    Text("reference.match.holeOffset \(counts.offset)")
                }
            }
            .font(.caption.bold())
            .foregroundStyle(AppTheme.ng)
            if comparison.issues.isEmpty {
                Label("reference.match.holesOk", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(AppTheme.ok)
            }
        }
    }

    private func holeIssueCounts(_ comparison: HoleDetector.HoleComparison) -> (missing: Int, extra: Int, blocked: Int, offset: Int) {
        var missing = 0, extra = 0, blocked = 0, offset = 0
        for issue in comparison.issues {
            switch issue {
            case .missing: missing += 1
            case .extra: extra += 1
            case .blocked: blocked += 1
            case .offset: offset += 1
            }
        }
        return (missing, extra, blocked, offset)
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
