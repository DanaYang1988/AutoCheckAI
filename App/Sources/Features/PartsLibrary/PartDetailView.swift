import SwiftUI
import SwiftData
import AutoCheckCore

/// 零件详情页：零件库条目可点击进入（此前行不可点，真机反馈"点击不了"）。
/// 展示零件规格、各车型标准数量（来自激活规则集）、相似件关系与样张状态，
/// 回答"零件库是干啥用的"：零件档案 + 检测需求速查。
struct PartDetailView: View {
    let part: PartEntity
    @Query(sort: \PartEntity.partIDRaw) private var parts: [PartEntity]
    @Query private var ruleSets: [RuleSetEntity]
    @Query private var samples: [ReferenceSampleEntity]

    private var partsByName: [String: PartEntity] {
        Dictionary(uniqueKeysWithValues: parts.map { ($0.partIDRaw, $0) })
    }

    /// 该零件在各车型激活规则集中的标准数量
    private var standardInfos: [(count: Int, vehicle: String, version: String)] {
        var result: [(count: Int, vehicle: String, version: String)] = []
        for entity in ruleSets where entity.isActive {
            guard let ruleSet = try? JSONDecoder().decode(AssemblyRuleSet.self, from: entity.payloadJSON) else { continue }
            for expectation in ruleSet.expectations where expectation.partID.rawValue == part.partIDRaw {
                result.append((expectation.requiredCount, ruleSet.vehicleModelCode, ruleSet.version))
            }
        }
        return result
    }

    /// 相似件清单（规则集声明）
    private var similarPartIDs: [String] {
        var ids: [String] = []
        for entity in ruleSets where entity.isActive {
            guard let ruleSet = try? JSONDecoder().decode(AssemblyRuleSet.self, from: entity.payloadJSON) else { continue }
            for expectation in ruleSet.expectations where expectation.partID.rawValue == part.partIDRaw {
                ids.append(contentsOf: expectation.similarPartIDs.map(\.rawValue))
            }
        }
        return Array(Set(ids)).sorted()
    }

    private var hasSample: Bool {
        samples.contains { $0.partIDRaw == part.partIDRaw }
    }

    var body: some View {
        Form {
            Section("parts.detail.basic") {
                HStack(spacing: 12) {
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
                            .font(.headline)
                        Text(part.partIDRaw)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("parts.detail.category") {
                    Text(LocalizedStringKey("part.category.\(part.categoryRaw)"))
                }
            }

            Section("parts.detail.standard") {
                if standardInfos.isEmpty {
                    Text("parts.noStandard")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(standardInfos, id: \.vehicle) { info in
                        HStack {
                            Text(info.vehicle)
                                .font(.subheadline.bold())
                            Spacer()
                            Text("parts.standardCount \(info.count)")
                                .font(.subheadline.bold())
                                .foregroundStyle(AppTheme.primary)
                            Text("parts.detail.ruleVersion \(info.version)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("parts.detail.similar") {
                if similarPartIDs.isEmpty {
                    Text("parts.detail.similarNone")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(similarPartIDs, id: \.self) { id in
                        HStack {
                            Text(partsByName[id]?.nameZh ?? id)
                                .font(.subheadline)
                            Spacer()
                            Text(id)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("parts.detail.sample") {
                Label(
                    hasSample ? "parts.detail.sampleYes" : "parts.detail.sampleNo",
                    systemImage: hasSample ? "checkmark.circle.fill" : "camera"
                )
                .font(.subheadline)
                .foregroundStyle(hasSample ? AppTheme.ok : AppTheme.review)
            }

            Section {
                Label("parts.demoImageNote", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(AppTheme.demo)
            }
        }
        .themeBackground()
        .navigationTitle("parts.detail.title")
        .navigationBarTitleDisplayMode(.inline)
    }
}
