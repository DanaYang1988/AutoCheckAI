import SwiftUI
import SwiftData
import AutoCheckCore

/// 零件库：零件占位图（SF Symbol，明确标注演示占位）、名称、编号、类别、标准数量。
/// 标准数量来自该零件所属车型的激活规则集（requiredCount）。
struct PartsLibraryView: View {
    @Query(sort: \PartEntity.partIDRaw) private var parts: [PartEntity]
    @Query private var ruleSets: [RuleSetEntity]

    /// partID → (标准数量, 来源车型)
    private var standardCounts: [String: (count: Int, vehicle: String)] {
        var result: [String: (count: Int, vehicle: String)] = [:]
        for entity in ruleSets where entity.isActive {
            guard let ruleSet = try? JSONDecoder().decode(AssemblyRuleSet.self, from: entity.payloadJSON) else { continue }
            for expectation in ruleSet.expectations {
                result[expectation.partID.rawValue] = (expectation.requiredCount, ruleSet.vehicleModelCode)
            }
        }
        return result
    }

    var body: some View {
        List {
            Section {
                // 诚实性声明：零件图片为演示占位图
                Label("parts.demoImageNote", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(AppTheme.demo)
            }

            Section("parts.title") {
                ForEach(parts) { part in
                    NavigationLink {
                        PartDetailView(part: part)
                    } label: {
                        PartLibraryRow(part: part, standard: standardCounts[part.partIDRaw])
                    }
                }
            }
        }
        .themeBackground()
        .navigationTitle("parts.title")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 零件库行：占位图 + 名称/编号/类别 + 标准数量
private struct PartLibraryRow: View {
    let part: PartEntity
    let standard: (count: Int, vehicle: String)?

    var body: some View {
        HStack(spacing: 12) {
            // 演示占位图（SF Symbol 替代真实零件图片）
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(AppTheme.primaryLight)
                    .frame(width: 56, height: 56)
                Image(systemName: part.symbolName)
                    .font(.system(size: 24))
                    .foregroundStyle(AppTheme.primary)
                    .frame(width: 56, height: 56)
                Text("parts.demoImage")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .background(AppTheme.demo, in: Capsule())
                    .offset(x: -2, y: -2)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(part.nameZh)
                    .font(.subheadline.bold())
                    .foregroundStyle(AppTheme.primaryDark)
                Text(part.partIDRaw)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(LocalizedStringKey("part.category.\(part.categoryRaw)"))
                    .font(.caption2)
                    .statusBadge(AppTheme.primary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                if let standard {
                    Text("parts.standardCount \(standard.count)")
                        .font(.subheadline.bold())
                        .foregroundStyle(AppTheme.primary)
                    Text(standard.vehicle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("parts.noStandard")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
