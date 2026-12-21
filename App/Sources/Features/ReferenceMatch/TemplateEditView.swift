import SwiftUI
import SwiftData

/// 模板编辑页（参考设备同款工作流）：
/// 在样张照片上**拖拽框选检测区域**（建议逐特征框选、别框太大），
/// 并设置比对差异分阈值（默认 400）。检测时比对限定在框选区域内。
struct TemplateEditView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let sample: ReferenceSampleEntity

    @State private var regions: [CGRect] = []
    @State private var thresholdScore: Double = 400
    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 12) {
            // 画布：样张 + 已选区域（绿框）+ 拖拽中（黄框）
            Group {
                if let image {
                    GeometryReader { outer in
                        let fitted = fittedRect(imageSize: image.size, in: outer.size)
                        ZStack {
                            Image(uiImage: image)
                                .resizable()
                            ForEach(Array(regions.enumerated()), id: \.offset) { _, region in
                                RoundedRectangle(cornerRadius: 2)
                                    .strokeBorder(AppTheme.ok, lineWidth: 2.5)
                                    .frame(
                                        width: region.width * fitted.width,
                                        height: region.height * fitted.height
                                    )
                                    .position(
                                        x: region.midX * fitted.width,
                                        y: region.midY * fitted.height
                                    )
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
                        .position(x: outer.size.width / 2, y: outer.size.height / 2)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 4, coordinateSpace: .local)
                                .onChanged { value in
                                    if dragStart == nil { dragStart = value.startLocation }
                                    dragCurrent = value.location
                                }
                                .onEnded { value in
                                    if let start = dragStart {
                                        let rect = rect(from: start, to: value.location, in: fitted.size)
                                        if rect.width > 20, rect.height > 20 {
                                            regions.append(rect)
                                        }
                                    }
                                    dragStart = nil
                                    dragCurrent = nil
                                }
                        )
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
                    ForEach(Array(regions.enumerated()), id: \.offset) { index, region in
                        HStack(spacing: 4) {
                            Text("template.edit.region \(index + 1)")
                                .font(.caption.bold())
                                .foregroundStyle(AppTheme.primaryDark)
                            Button {
                                regions.remove(at: index)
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
                Button("template.edit.clear") {
                    regions.removeAll()
                }
                .buttonStyle(SecondaryActionButtonStyle())
                Button("template.edit.save") {
                    save()
                }
                .buttonStyle(PrimaryActionButtonStyle())
            }
            .padding(.horizontal)
            .padding(.bottom, 16)
        }
        .themeBackground()
        .navigationTitle("template.edit.title")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            image = UIImage(contentsOfFile: ReferenceSampleStore.shared.url(forRelativePath: sample.imageRelativePath).path)
            regions = ReferenceMatchService.decodeRegions(sample.regionsJSON)
            thresholdScore = Double(sample.thresholdScore)
        }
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

    // MARK: - 保存

    private func save() {
        sample.regionsJSON = ReferenceMatchService.encodeRegions(regions)
        sample.thresholdScore = Int(thresholdScore)
        try? modelContext.save()
        dismiss()
    }
}
