import SwiftUI
import SwiftData
import AutoCheckCore

/// 历史检测记录列表（详情页 M6：读 resultJSON 快照渲染检测框叠加图）。
struct HistoryView: View {
    @Query(sort: \InspectionRecordEntity.createdAt, order: .reverse)
    private var records: [InspectionRecordEntity]

    var body: some View {
        NavigationStack {
            Group {
                if records.isEmpty {
                    ContentUnavailableView("history.empty", systemImage: "clock")
                } else {
                    List(records) { record in
                        NavigationLink(value: record) {
                            HistoryRow(record: record)
                        }
                    }
                }
            }
            .navigationTitle("tab.history")
            .navigationDestination(for: InspectionRecordEntity.self) { record in
                HistoryDetailView(record: record)
            }
        }
    }
}

/// 历史记录行：结论色条 + 车型 + 时间 + 版本 + 演示章
private struct HistoryRow: View {
    let record: InspectionRecordEntity

    private var verdict: InspectionVerdict? {
        InspectionVerdict(rawValue: record.verdictRaw)
    }

    var body: some View {
        HStack(spacing: 12) {
            // 结论色条
            RoundedRectangle(cornerRadius: 2)
                .fill(L10n.verdictColor(verdict ?? .review))
                .frame(width: 5)
                .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(record.vehicleModelCode)
                        .font(.headline)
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
                Text("history.versions \(record.ruleSetVersion) \(record.modelVersion)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if let verdict {
                Text(L10n.verdictKey(verdict))
                    .font(.subheadline.bold())
                    .foregroundStyle(L10n.verdictColor(verdict))
            }
        }
        .padding(.vertical, 4)
    }
}
