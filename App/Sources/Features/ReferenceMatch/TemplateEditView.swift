import SwiftUI
import SwiftData

/// 模板编辑页（参考设备同款工作流）：
/// 在样张照片上拖拽框选检测区域（建议逐特征框选、别框太大）+ 一键自动框选
/// （阈值分割描边的外接框），并设置比对差异分阈值（默认 400）。
/// 检测时比对限定在框选区域内。
struct TemplateEditView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let sample: ReferenceSampleEntity

    /// 区域盒子（Identifiable——删除按 ID 安全移除，避免 enumerated+remove(at:) 崩溃）
    struct RegionBox: Identifiable {
        let id = UUID()
        var rect: CGRect
    }

    @State private var regions: [RegionBox] = []
    @State private var thresholdScore: Double = 400
    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var image: UIImage?
    /// 孔特征（画布归一化坐标；模板随样张保存，可重新识别/手动增删）
    @State private var holes: [HoleDetector.DetectedHole] = []
    /// 分割阈值微调（负=更敏感；边缘识别不准时现场调）
    @State private var thresholdOffset: Double = 0
    /// 最小孔面积（降低孔误判）
    @State private var minHoleArea: Double = Double(HoleDetector.defaultMinHoleArea)
    /// 添加孔模式：开启后点击照片添加孔
    @State private var addingHole = false
    /// 添加区域模式：开启后点击照片添加区域框、点已有框删除
    @State private var addingRegion = false
    /// 拖拽移动：拖动开始时命中的区域（移动而非新画）
    @State private var movingRegionID: UUID?
    /// 模板轮廓（画布归一化坐标；叠加显示"描出轮廓"）
    @State private var outlinePoints: [CGPoint] = []

    var body: some View {
        VStack(spacing: 12) {
            // 画布：样张 + 已选区域（绿框）+ 孔标注（橙圈）+ 拖拽中（黄框）
            Group {
                if let image {
                    GeometryReader { outer in
                        photoCanvas(image, outerSize: outer.size)
                    }
                } else {
                    ContentUnavailableView("template.edit.noImage", systemImage: "photo")
                }
            }
            .background(Color.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)

            // 区域列表（可删除）
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if regions.isEmpty {
                        Text("template.edit.noRegions")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(regions.enumerated()), id: \.element.id) { index, box in
                        HStack(spacing: 4) {
                            Text("template.edit.region \(index + 1)")
                                .font(.caption.bold())
                                .foregroundStyle(AppTheme.primaryDark)
                            Button {
                                regions.removeAll { $0.id == box.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(AppTheme.ng)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(AppTheme.primaryLight, in: Capsule())
                    }
                }
                .padding(.horizontal)
            }

            // 孔特征（自动识别 + 手动增删）
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    Text("template.edit.holesCount \(holes.count)")
                        .font(.subheadline.bold())
                        .foregroundStyle(AppTheme.primaryDark)
                    Button("template.edit.redetectHoles") {
                        redetectHoles()
                    }
                    .font(.caption.bold())
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.primary)
                    Button(addingHole ? "template.edit.addHoleDone" : "template.edit.addHole") {
                        addingHole.toggle()
                    }
                    .font(.caption.bold())
                    .buttonStyle(.plain)
                    .foregroundStyle(addingHole ? AppTheme.ng : AppTheme.primary)
                }
                if addingHole {
                    Text("template.edit.addHoleHint")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.ng)
                }
                // 孔列表（可逐孔删除）
                if !holes.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(holes.enumerated()), id: \.offset) { index, _ in
                                HStack(spacing: 4) {
                                    Text("template.edit.hole \(index + 1)")
                                        .font(.caption.bold())
                                        .foregroundStyle(AppTheme.primaryDark)
                                    Button {
                                        holes.remove(at: index)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(AppTheme.ng)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(AppTheme.primaryLight, in: Capsule())
                            }
                        }
                        .padding(.horizontal)
                    }
                }
            }
            .padding(.horizontal)

            // 分割参数（边缘识别不准/孔误判时现场按零件调）
            HStack(spacing: 8) {
                Text("template.edit.thresholdOffset")
                    .font(.caption.bold())
                    .foregroundStyle(AppTheme.primaryDark)
                Spacer()
                Stepper(value: $thresholdOffset, in: -40...40, step: 5) {
                    Text("\(Int(thresholdOffset))")
                        .font(.caption.monospacedDigit())
                }
                .fixedSize()
                Text("template.edit.minHoleArea")
                    .font(.caption.bold())
                    .foregroundStyle(AppTheme.primaryDark)
                // 范围 2...200：默认 6（防硬标）；零件真有极小孔时调到 2 重新识别
                // （0.8.3 起默认值 6 低于旧下限 8，范围下限必须跟上）
                Stepper(value: $minHoleArea, in: 2...200, step: 4) {
                    Text("\(Int(minHoleArea))")
                        .font(.caption.monospacedDigit())
                }
                .fixedSize()
            }
            .padding(.horizontal)

            // 阈值设置
            HStack {
                Text("template.edit.threshold")
                    .font(.subheadline.bold())
                    .foregroundStyle(AppTheme.primaryDark)
                Spacer()
                Stepper(value: $thresholdScore, in: 100...900, step: 50) {
                    Text("\(Int(thresholdScore))")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(AppTheme.primary)
                }
                .fixedSize()
            }
            .padding(.horizontal)
            Text("template.edit.thresholdHint")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal)

            Spacer()

            // 操作
            HStack(spacing: 12) {
                Button(addingRegion ? "template.edit.addRegionDone" : "template.edit.addRegion") {
                    addingRegion.toggle()
                    addingHole = false
                }
                .buttonStyle(SecondaryActionButtonStyle())
                Button("template.edit.autoRegion") {
                    autoSelectRegion()
                }
                .buttonStyle(SecondaryActionButtonStyle())
                Button("template.edit.redetectOutline") {
                    redetectOutline()
                }
                .buttonStyle(SecondaryActionButtonStyle())
                Button("template.edit.save") {
                    save()
                }
                .buttonStyle(PrimaryActionButtonStyle())
            }
            .padding(.horizontal)
            .padding(.bottom, 16)
            if addingRegion {
                Text("template.edit.addRegionHint")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.ng)
                    .padding(.horizontal)
            }
        }
        .themeBackground()
        .navigationTitle("template.edit.title")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            image = UIImage(contentsOfFile: ReferenceSampleStore.shared.url(forRelativePath: sample.imageRelativePath).path)
            regions = ReferenceMatchService.decodeRegions(sample.regionsJSON).map { RegionBox(rect: $0) }
            thresholdScore = Double(sample.thresholdScore)
            holes = ReferenceMatchService.decodeHoles(sample.holesJSON)
            thresholdOffset = Double(sample.thresholdOffset)
            minHoleArea = Double(sample.minHoleArea)
            outlinePoints = ReferenceMatchService.decodePoints(sample.contourPointsJSON)
        }
    }

    // MARK: - 孔手动增删

    /// 照片坐标 → 画布归一化坐标（正向映射）
    private func forwardMap(_ p: CGPoint) -> CGPoint {
        guard let image, let cg = image.cgImage else { return p }
        let geometry = ImageUtils.letterbox(
            imageWidth: cg.width, imageHeight: cg.height, targetWidth: 640, targetHeight: 640
        )
        return CGPoint(
            x: max(min((p.x * CGFloat(cg.width) * geometry.scale + geometry.dx) / 640.0, 1), 0),
            y: max(min((p.y * CGFloat(cg.height) * geometry.scale + geometry.dy) / 640.0, 1), 0)
        )
    }

    /// 添加孔：点击位置（fitted 空间）→ 照片归一化 → 画布归一化
    private func addHole(at location: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let photoPoint = CGPoint(
            x: max(min(location.x / size.width, 1), 0),
            y: max(min(location.y / size.height, 1), 0)
        )
        let canvas = forwardMap(photoPoint)
        holes.append(HoleDetector.DetectedHole(center: canvas, relativeArea: 0.02))
        addingHole = false
    }

    // MARK: - 孔特征重识别

    /// 孔坐标（画布归一化 → 原图归一化，供照片叠加显示）
    private func unmap(_ p: CGPoint) -> CGPoint {
        guard let image, let cg = image.cgImage else { return p }
        let geometry = ImageUtils.letterbox(
            imageWidth: cg.width, imageHeight: cg.height, targetWidth: 640, targetHeight: 640
        )
        return CGPoint(
            x: max(min((p.x * 640 - geometry.dx) / geometry.scale / CGFloat(cg.width), 1), 0),
            y: max(min((p.y * 640 - geometry.dy) / geometry.scale / CGFloat(cg.height), 1), 0)
        )
    }

    /// 重新描边：按当前边缘阈值重跑分割描边（轮廓识别优化——现场调阈值
    /// 后立即刷新轮廓），并同步重识别孔
    private func redetectOutline() {
        guard let image,
              let cg = image.cgImage,
              let buffer = ImageUtils.pixelBuffer(from: cg, width: 640, height: 640),
              let grid = ImageDiffEngine.luminanceGrid(from: buffer, size: 128),
              let outline = ObjectSegmenter.outline(
                fromGray: grid, width: 128, height: 128,
                thresholdOffset: Float(thresholdOffset)
              ),
              outline.count >= 8 else { return }
        outlinePoints = ReferenceMatchService.smoothOutline(outline)
        holes = HoleDetector.detect(
            fromGray: grid, width: 128, height: 128,
            minArea: Int(minHoleArea), thresholdOffset: Float(thresholdOffset)
        ).filter {
            ReferenceMatchService.pointInPolygon($0.center, polygon: outline)
        }
    }

    private func redetectHoles() {
        guard let image,
              let cg = image.cgImage,
              let buffer = ImageUtils.pixelBuffer(from: cg, width: 640, height: 640),
              let grid = ImageDiffEngine.luminanceGrid(from: buffer, size: 128) else { return }
        holes = HoleDetector.detect(
            fromGray: grid, width: 128, height: 128,
            minArea: Int(minHoleArea), thresholdOffset: Float(thresholdOffset)
        ).filter {
            ReferenceMatchService.pointInPolygon($0.center, polygon: outlinePoints)
        }
    }

    // MARK: - 画布（拆分子视图，避免超深表达式类型检查超时）

    private func photoCanvas(_ image: UIImage, outerSize: CGSize) -> some View {
        let fitted = fittedRect(imageSize: image.size, in: outerSize)
        return ZStack {
            Image(uiImage: image)
                .resizable()
            // 模板轮廓描边（黄绿多边形——"描出轮廓"）
            let mapped = outlinePoints.map { unmap($0) }
            if mapped.count >= 3 {
                Path { path in
                    path.move(to: CGPoint(x: mapped[0].x * fitted.width, y: mapped[0].y * fitted.height))
                    for point in mapped.dropFirst() {
                        path.addLine(to: CGPoint(x: point.x * fitted.width, y: point.y * fitted.height))
                    }
                    path.closeSubpath()
                }
                .stroke(AppTheme.review.opacity(0.85), lineWidth: 2.5)
            }
            ForEach(regions) { box in
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(AppTheme.ok, lineWidth: 2.5)
                    .frame(
                        width: box.rect.width * fitted.width,
                        height: box.rect.height * fitted.height
                    )
                    .position(
                        x: box.rect.midX * fitted.width,
                        y: box.rect.midY * fitted.height
                    )
            }
            // 特征标注（尺寸随实际半径；橙=孔类，蓝=螺柱类）
            ForEach(Array(holes.enumerated()), id: \.offset) { _, hole in
                let p = unmap(hole.center)
                let diameter = max(10, min(CGFloat(hole.radius) * 2 * fitted.width, 56))
                Circle()
                    .strokeBorder(hole.kind == .stud ? Color.blue : AppTheme.review, lineWidth: 2.5)
                    .frame(width: diameter, height: diameter)
                    .position(x: p.x * fitted.width, y: p.y * fitted.height)
            }
            if let start = dragStart, let current = dragCurrent {
                let r = rect(from: start, to: current, in: fitted.size)
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(AppTheme.review, lineWidth: 2.5)
                    .frame(width: r.width * fitted.width, height: r.height * fitted.height)
                    .position(x: r.midX * fitted.width, y: r.midY * fitted.height)
            }
        }
        .frame(width: fitted.width, height: fitted.height)
        .position(x: outerSize.width / 2, y: outerSize.height / 2)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .local)
                .onChanged { value in
                    if dragStart == nil {
                        dragStart = value.startLocation
                        // 起点命中已有区域 → 拖动移动该区域（手动调整空位区域位置）
                        if !addingRegion {
                            movingRegionID = hitTestRegion(value.startLocation, in: fitted.size)?.id
                        }
                    }
                    dragCurrent = value.location
                }
                .onEnded { value in
                    defer { dragStart = nil; dragCurrent = nil; movingRegionID = nil }
                    guard let start = dragStart else { return }
                    if let movingID = movingRegionID,
                       let index = regions.firstIndex(where: { $0.id == movingID }) {
                        // 移动：按拖拽位移平移区域
                        let dx = (value.location.x - start.x) / fitted.width
                        let dy = (value.location.y - start.y) / fitted.height
                        var rect = regions[index].rect
                        rect.origin.x = max(min(rect.origin.x + dx, 1 - rect.width), 0)
                        rect.origin.y = max(min(rect.origin.y + dy, 1 - rect.height), 0)
                        regions[index].rect = rect
                        return
                    }
                    let r = rect(from: start, to: value.location, in: fitted.size)
                    if r.width > 20, r.height > 20 {
                        regions.append(RegionBox(rect: r))
                    }
                }
        )
        .simultaneousGesture(
            SpatialTapGesture()
                .onEnded { value in
                    if addingHole {
                        addHole(at: value.location, in: fitted.size)
                    } else if addingRegion {
                        // 点已有点框 → 删除；点空白 → 添加默认大小区域框
                        if let hit = hitTestRegion(value.location, in: fitted.size) {
                            regions.removeAll { $0.id == hit.id }
                        } else {
                            let center = CGPoint(
                                x: max(min(value.location.x / fitted.width, 1), 0),
                                y: max(min(value.location.y / fitted.height, 1), 0)
                            )
                            let size = 0.15
                            let rect = CGRect(
                                x: max(min(center.x - size / 2, 1 - size), 0),
                                y: max(min(center.y - size / 2, 1 - size), 0),
                                width: size, height: size
                            )
                            regions.append(RegionBox(rect: rect))
                        }
                    }
                }
        )
    }

    /// 命中测试：点是否落在某区域框内（扩 6pt 便于手指点选）
    private func hitTestRegion(_ point: CGPoint, in size: CGSize) -> RegionBox? {
        guard size.width > 0, size.height > 0 else { return nil }
        let tolerance = CGPoint(x: 6 / size.width, y: 6 / size.height)
        for box in regions.reversed() {
            let rect = box.rect.insetBy(dx: -tolerance.x, dy: -tolerance.y)
            let x = point.x / size.width
            let y = point.y / size.height
            if rect.contains(CGPoint(x: x, y: y)) {
                return box
            }
        }
        return nil
    }

    // MARK: - 坐标

    /// 图像在容器内等比例适配矩形
    private func fittedRect(imageSize: CGSize, in size: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, size.width > 0, size.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let scale = min(size.width / imageSize.width, size.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// 拖拽两点 → 归一化矩形（限制在画布内）
    private func rect(from start: CGPoint, to end: CGPoint, in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        let x0 = max(min(start.x, end.x), 0), x1 = min(max(start.x, end.x), size.width)
        let y0 = max(min(start.y, end.y), 0), y1 = min(max(start.y, end.y), size.height)
        return CGRect(
            x: x0 / size.width, y: y0 / size.height,
            width: (x1 - x0) / size.width, height: (y1 - y0) / size.height
        )
    }

    // MARK: - 自动框选（阈值分割描边的外接框）

    private func autoSelectRegion() {
        guard let image,
              let cg = image.cgImage,
              let buffer = ImageUtils.pixelBuffer(from: cg, width: 640, height: 640),
              let grid = ImageDiffEngine.luminanceGrid(from: buffer, size: 128),
              let outline = ObjectSegmenter.outline(fromGray: grid, width: 128, height: 128),
              !outline.isEmpty else { return }
        let xs = outline.map(\.x), ys = outline.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return }
        // 画布（640 letterbox）归一化 → 原图归一化（与 compare() 的正向映射相反）
        let geometry = ImageUtils.letterbox(
            imageWidth: cg.width, imageHeight: cg.height, targetWidth: 640, targetHeight: 640
        )
        func unmap(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(
                x: max(min((x * 640 - geometry.dx) / geometry.scale / CGFloat(cg.width), 1), 0),
                y: max(min((y * 640 - geometry.dy) / geometry.scale / CGFloat(cg.height), 1), 0)
            )
        }
        let p0 = unmap(minX, minY)
        let p1 = unmap(maxX, maxY)
        let w = max(p1.x - p0.x, 0.05)
        let h = max(p1.y - p0.y, 0.05)
        regions = [RegionBox(rect: CGRect(x: p0.x, y: p0.y, width: w, height: h))]
    }

    // MARK: - 保存

    private func save() {
        sample.regionsJSON = ReferenceMatchService.encodeRegions(regions.map(\.rect))
        sample.thresholdScore = Int(thresholdScore)
        sample.holesJSON = ReferenceMatchService.encodeHoles(holes)
        sample.minHoleArea = Int(minHoleArea)
        sample.thresholdOffset = Int(thresholdOffset)
        sample.contourPointsJSON = ReferenceMatchService.encodePoints(outlinePoints)
        try? modelContext.save()
        dismiss()
    }
}
