import SwiftUI
import SwiftData
import UIKit
import AutoCheckCore

/// 历史检测详情：读 resultJSON 快照渲染（检测框叠加原图 + 问题清单 + 版本信息），
/// 与结果页共用 DetectionOverlayView；演示记录带"演示"章与横幅。
struct HistoryDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let record: InspectionRecordEntity

    @State private var envelope: InspectionRecordEnvelope?

    var body: some View {
        ScrollView {
            if let envelope {
                let result = envelope.result
                VStack(spacing: 16) {
                    HStack(spacing: 12) {
                        Image(systemName: verdictIcon(result.verdict))
                            .font(.system(size: 32))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.verdictKey(result.verdict))
                                .font(.title2.bold())
                            Text("history.versions \(result.ruleSetVersion) \(result.modelVersion)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if record.isDemo {
                            Text("history.demoBadge")
                                .font(.caption.bold())
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.orange.opacity(0.15), in: Capsule())
                        }
                    }
                    .padding(.horizontal)

                    if let image = loadImage() {
                        DetectionOverlayView(image: image, result: result)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .padding(.horizontal)
                    }

                    if let quality = envelope.imageQuality {
                        LabeledContent(
                            quality.verdict == .pass ? "quality.pass" : "quality.fail",
                            value: String(format: "%.0f", quality.metrics.laplacianVariance)
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                    }

                    if !result.issues.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("result.issues").font(.headline)
                            ForEach(Array(result.issues.enumerated()), id: \.offset) { _, issue in
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: issue.severity == .error ? "xmark.circle.fill" : "exclamationmark.circle.fill")
                                        .foregroundStyle(issue.severity == .error ? .red : .orange)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(L10n.issueMessage(issue.messageKey)).font(.subheadline)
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
                        .padding(.horizontal)
                    }

                    Text(record.createdAt, format: .dateTime.year().month().day().hour().minute().second())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical)
            } else {
                ContentUnavailableView("history.decodeFailed", systemImage: "exclamationmark.triangle")
            }
        }
        .navigationTitle("history.detail.title")
        .demoBannerIfNeeded(record.isDemo)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("history.delete", role: .destructive) {
                    deleteRecord()
                }
            }
        }
        .onAppear {
            envelope = try? InspectionRecordEnvelope.decode(record.resultJSON)
        }
    }

    private func loadImage() -> UIImage? {
        let url = ImageStore.shared.url(forRelativePath: record.imageRelativePath)
        return UIImage(contentsOfFile: url.path)
    }

    private func deleteRecord() {
        // 级联删除：数据库记录 + 磁盘图片文件
        try? ImageStore.shared.deleteFiles(relativePaths: [record.imageRelativePath, record.thumbnailRelativePath])
        modelContext.delete(record)
        try? modelContext.save()
        dismiss()
    }

    private func verdictIcon(_ verdict: InspectionVerdict) -> String {
        switch verdict {
        case .ok: "checkmark.circle.fill"
        case .review: "exclamationmark.triangle.fill"
        case .ng: "xmark.octagon.fill"
        }
    }
}
