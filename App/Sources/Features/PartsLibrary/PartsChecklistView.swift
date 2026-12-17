import SwiftUI
import SwiftData
import AutoCheckCore

/// 零件清单（零件库在该车型视角下的期望清单）：
/// 展示规则集版本与每个期望件的数量/区域/相似件/方向要求，确认后进入拍摄。
struct PartsChecklistView: View {
    @Query(sort: \PartEntity.partIDRaw) private var parts: [PartEntity]
    let ruleSet: AssemblyRuleSet
    /// 进入拍摄（父视图 push camera）
    let onStartCapture: () -> Void

    private var partsByName: [String: PartEntity] {
        Dictionary(uniqueKeysWithValues: parts.map { ($0.partIDRaw, $0) })
    }

    var body: some View {
        List {
            Section {
                LabeledContent("vehicle.ruleSetVersion", value: ruleSet.version)
            } footer: {
                Text("checklist.footer")
            }

            Section("checklist.title") {
                ForEach(ruleSet.expectations, id: \.partID) { expectation in
                    expectationRow(expectation)
                }
            }
        }
        .navigationTitle(ruleSet.vehicleModelCode)
        .safeAreaInset(edge: .bottom) {
            Button {
                onStartCapture()
            } label: {
                Text("checklist.startCapture")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .padding()
            .background(.bar)
        }
    }

    private func expectationRow(_ expectation: PartExpectation) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: partsByName[expectation.partID.rawValue]?.symbolName ?? "shippingbox")
                    .foregroundStyle(.tint)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(partsByName[expectation.partID.rawValue]?.nameZh ?? expectation.partID.rawValue)
                        .font(.subheadline.bold())
                    Text(expectation.partID.rawValue)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("checklist.count \(expectation.requiredCount)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                if expectation.zone != nil {
                    Label("checklist.zone", systemImage: "scope")
                }
                if expectation.requiresOrientationCheck {
                    Label("checklist.orientation", systemImage: "arrow.triangle.2.circlepath")
                }
                if !expectation.similarPartIDs.isEmpty {
                    let names = expectation.similarPartIDs.map(\.rawValue).joined(separator: "、")
                    Label("checklist.similar \(names)", systemImage: "exclamationmark.triangle")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
        }
        .padding(.vertical, 2)
    }
}
