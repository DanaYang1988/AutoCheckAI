import SwiftUI
import SwiftData
import UIKit
import AutoCheckCore

/// 检测结果页：裁决（OK 绿 / 复核 黄 / NG 红）+ 检测框叠加原图 + 零件明细表 + 问题清单 + 版本留痕。
/// 演示模式时顶部固定橙色横幅（.demoBanner）。
struct InspectionResultView: View {
    @Bindable var flow: InspectionFlowModel
    @Query(sort: \PartEntity.partIDRaw) private var parts: [PartEntity]
    /// 完成（父视图 pop 回工作台根）
    let onFinish: () -> Void
    /// 再检一次（父视图 pop 回相机并重置本次流程状态）
    let onRetake: () -> Void

    var body: some View {
        ScrollView {
            if let result = flow.result {
                VStack(spacing: 16) {
                    verdictHeader(result)

                    if let image = flow.capturedImage {
                        DetectionOverlayView(image: image, result: result)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .padding(.horizontal)
                    }

                    partDetailTable(result)

                    Text("result.meta \(result.vehicleModelCode) \(result.ruleSetVersion) \(result.modelVersion)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    issueList(result)

                    HStack(spacing: 14) {
                        Button("result.retake") { onRetake() }
                            .buttonStyle(SecondaryActionButtonStyle())
                        Button("result.finish") { onFinish() }
                            .buttonStyle(PrimaryActionButtonStyle())
                    }
                    .padding(.horizontal)
                    .padding(.bottom)
                }
                .padding(.top)
            }
        }
        .themeBackground()
        .navigationTitle("result.title")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .demoBannerIfNeeded(flow.result?.isDemo ?? false)
    }

    // MARK: - 零件明细表（型号/实际/标准/状态）

    private func partDetailTable(_ result: InspectionResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("result.partDetail")
                .font(.headline)
                .foregroundStyle(AppTheme.primaryDark)
                .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(flow.ruleSet?.expectations ?? [], id: \.partID) { expectation in
                let partID = expectation.partID
                let actual = result.counts[partID.rawValue] ?? 0
                let status = partStatus(for: partID, in: result)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(partName(for: partID))
                            .font(.subheadline.bold())
                            .foregroundStyle(AppTheme.primaryDark)
                        Text(partID.rawValue)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("result.actualVsStandard \(actual) \(expectation.requiredCount)")
                            .font(.subheadline.bold())
                            .foregroundStyle(status.0)
                        Text("result.actualSlashStandard")
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(status.1)
                        .font(.caption.bold())
                        .statusBadge(status.0)
                }
                .padding(12)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
                )
            }
        }
        .padding(.horizontal)
    }

    /// 零件状态：issues 中有 error → NG 红；有 warning → 复核 黄；否则 OK 绿
    private func partStatus(for partID: PartID, in result: InspectionResult) -> (Color, LocalizedStringKey) {
        let issues = result.issues.filter { $0.partID == partID }
        if issues.contains(where: { $0.severity == .error }) {
            return (AppTheme.ng, "verdict.ng")
        }
        if !issues.isEmpty {
            return (AppTheme.review, "verdict.review")
        }
        return (AppTheme.ok, "verdict.ok")
    }

    private func partName(for partID: PartID) -> String {
        parts.first { $0.partIDRaw == partID.rawValue }?.nameZh ?? partID.rawValue
    }

    // MARK: - 裁决头

    private func verdictHeader(_ result: InspectionResult) -> some View {
        HStack(spacing: 12) {
            Image(systemName: verdictIcon(result.verdict))
                .font(.system(size: 40))
            VStack(alignment: .leading) {
                Text(L10n.verdictKey(result.verdict))
                    .font(.title.bold())
                Text("result.issueCount \(result.issues.count)")
                    .font(.subheadline)
                    .opacity(0.8)
            }
            Spacer()
        }
        .foregroundStyle(.white)
        .padding()
        .frame(maxWidth: .infinity)
        .background(L10n.verdictColor(result.verdict).gradient, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
    }

    private func verdictIcon(_ verdict: InspectionVerdict) -> String {
        switch verdict {
        case .ok: "checkmark.circle.fill"
        case .review: "exclamationmark.triangle.fill"
        case .ng: "xmark.octagon.fill"
        }
    }

    // MARK: - 问题清单

    private func issueList(_ result: InspectionResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !result.issues.isEmpty {
                Text("result.issues")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(Array(result.issues.enumerated()), id: \.offset) { _, issue in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: issue.severity == .error ? "xmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(issue.severity == .error ? .red : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.issueMessage(issue.messageKey))
                                .font(.subheadline)
                            Text(issue.partID.rawValue)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .padding(.horizontal)
    }
}

/// 检测框叠加：原图 + 归一化检测框（颜色按该零件的问题严重度：红=error、黄=warning、绿=正常）。
/// 复用性强：结果页与历史详情页共用（历史页读快照渲染，同一渲染路径）。
struct DetectionOverlayView: View {
    let image: UIImage
    let result: InspectionResult

    var body: some View {
        GeometryReader { geometry in
            let imageSize = image.size
            let container = geometry.size
            // scaledToFit 的显示矩形（含上下或左右留白）
            let displayRect = displayRect(imageSize: imageSize, container: container)

            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: container.width, height: container.height)

                ForEach(result.detections, id: \.detectionID) { detection in
                    let rect = CGRect(
                        x: displayRect.minX + CGFloat(detection.box.x) * displayRect.width,
                        y: displayRect.minY + CGFloat(detection.box.y) * displayRect.height,
                        width: CGFloat(detection.box.width) * displayRect.width,
                        height: CGFloat(detection.box.height) * displayRect.height
                    )
                    ZStack(alignment: .topLeading) {
                        Rectangle()
                            .stroke(color(for: detection), lineWidth: 2)
                        Text("\(detection.partID.rawValue) \(Int(detection.confidence * 100))%")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(color(for: detection).opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
                            .offset(x: -2, y: -18)
                    }
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .aspectRatio(image.size, contentMode: .fit)
    }

    private func color(for detection: PartDetection) -> Color {
        let issues = result.issues.filter { $0.partID == detection.partID }
        if issues.contains(where: { $0.severity == .error }) { return .red }
        if !issues.isEmpty { return .yellow }
        return .green
    }

    private func displayRect(imageSize: CGSize, container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (container.width - size.width) / 2,
            y: (container.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }
}

extension View {
    /// 演示模式下在顶部固定展示橙色横幅
    @ViewBuilder
    func demoBannerIfNeeded(_ isDemo: Bool) -> some View {
        if isDemo {
            safeAreaInset(edge: .top, spacing: 0) { DemoBanner() }
        } else {
            self
        }
    }
}
