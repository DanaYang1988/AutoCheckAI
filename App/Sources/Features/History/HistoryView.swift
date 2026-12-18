import SwiftUI
import SwiftData
import AutoCheckCore

/// 历史 Tab（壳）：内容由 HistoryListView 承载（首页"检测记录"入口复用同一列表）。
struct HistoryView: View {
    var body: some View {
        NavigationStack {
            HistoryListView()
        }
    }
}

/// 历史检测记录列表：时间、车型、结论色条、异常摘要、演示章；可推入详情页。
struct HistoryListView: View {
    @Query(sort: \InspectionRecordEntity.createdAt, order: .reverse)
    private var records: [InspectionRecordEntity]

    var body: some View {
        Group {
            if records.isEmpty {
                ContentUnavailableView("history.empty", systemImage: "clock")
                    .themeBackground()
            } else {
                List(records) { record in
                    NavigationLink(value: record) {
                        HistoryRow(record: record)
                    }
                }
                .themeBackground()
            }
        }
        .navigationTitle("tab.history")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: InspectionRecordEntity.self) { record in
            HistoryDetailView(record: record)
        }
    }
}

/// 历史记录行：结论色条 + 车型 + 时间 + 异常摘要 + 版本 + 演示章
private struct HistoryRow: View {
    let record: InspectionRecordEntity

    private var verdict: InspectionVerdict? {
        InspectionVerdict(rawValue: record.verdictRaw)
    }

    /// 异常摘要：快照中第一条问题（"漏装 · BJ7-HINGE-L"）
    private var issueSummary: (messageKey: String, partID: String)? {
        guard let envelope = try? InspectionRecordEnvelope.decode(record.resultJSON),
              let first = envelope.result.issues.first else { return nil }
        return (first.messageKey, first.partID.rawValue)
    }

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(AppTheme.verdictColor(verdict ?? .review))
                .frame(width: 5)
                .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(record.vehicleModelCode)
                        .font(.headline)
                        .foregroundStyle(AppTheme.primaryDark)
                    if record.isDemo {
                        Text("history.demoBadge")
                            .font(.caption2.bold())
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.orange.opacity(0.15), in: Capsule())
                    }
                }
                Text(record.createdAt, format: .dateTime.year().month().day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)

                // 异常详情摘要
                if let summary = issueSummary {
                    HStack(spacing: 4) {
                        Text(L10n.issueMessage(summary.messageKey))
                            .lineLimit(1)
                        Text(summary.partID)
                            .lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(AppTheme.ng)
                } else if verdict == .ok {
                    Text("history.noIssues")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.ok)
                }
            }
            Spacer()
            if let verdict {
                Text(L10n.verdictKey(verdict))
                    .font(.subheadline.bold())
                    .statusBadge(AppTheme.verdictColor(verdict))
            }
        }
        .padding(.vertical, 4)
    }
}
