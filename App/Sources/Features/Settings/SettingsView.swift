import SwiftUI
import SwiftData
import AutoCheckCore

/// 设置：演示模式与场景切换、模型版本列表、语言说明、关于、退出登录。
struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \MLModelInfoEntity.name) private var models: [MLModelInfoEntity]
    @State private var selfTestReport: AISelfTestReport?
    @State private var showDemoVideo = false

    /// 应用版本号（Bundle 读取，与 project.yml MARKETING_VERSION 一致）
    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    var body: some View {
        // @Observable 对象需 @Bindable 包装才能产生绑定（Toggle/Picker）
        @Bindable var appState = appState
        NavigationStack {
            Form {
                Section("settings.demoMode") {
                    Toggle("settings.demoModeToggle", isOn: $appState.isDemoMode)
                    Picker("settings.scenario", selection: $appState.scenario) {
                        ForEach(ScriptedScenario.allCases, id: \.self) { scenario in
                            Text(L10n.scenarioKey(scenario)).tag(scenario)
                        }
                    }
                    Text("settings.demoModeNote")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("settings.models") {
                    ForEach(models) { model in
                        ModelRow(model: model)
                    }
                    Button("ai.selfTest") {
                        // @Model 实体非 Sendable：先映射为登记快照再跨任务传递
                        let registrations = models.map {
                            AIModelRegistration(name: $0.name, version: $0.version, installedAt: $0.installedAt)
                        }
                        Task {
                            selfTestReport = await AIInferenceSelfTest.run(
                                entities: registrations,
                                testImage: AIInferenceSelfTest.loadTestImage()
                            )
                        }
                    }
                    if let report = selfTestReport {
                        SelfTestRow(report: report)
                    }
                }

                Section("settings.language") {
                    Text("settings.languageInfo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("settings.account") {
                    if let username = appState.loggedInUsername {
                        Text("settings.loggedInAs \(username)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button("settings.logout", role: .destructive) {
                        appState.logout()
                    }
                }

                Section("settings.about") {
                    // 应用版本（Bundle 读取，随每次迭代递增）
                    Text("settings.appVersion \(Self.appVersion)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.primaryDark)
                    Text("settings.version \(AutoCheckCoreInfo.version)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("settings.watchDemoVideo") {
                        showDemoVideo = true
                    }
                }
            }
            .navigationTitle("tab.settings")
        }
        .sheet(isPresented: $showDemoVideo) {
            DemoVideoView()
        }
    }
}

/// 自检结果行：结论 + 各模型状态
private struct SelfTestRow: View {
    let report: AISelfTestReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LocalizedStringKey(report.messageKey))
                .font(.caption.bold())
                .foregroundStyle(report.detectionRan ? AppTheme.ok : AppTheme.demo)
            ForEach(AIModelCatalog.allModelNames, id: \.self) { name in
                HStack {
                    Image(systemName: report.modelStatus[name] == true ? "checkmark.circle.fill" : "minus.circle")
                        .foregroundStyle(report.modelStatus[name] == true ? AppTheme.ok : .secondary)
                    Text(name)
                        .font(.caption2)
                    Spacer()
                }
            }
            if report.detectionRan {
                HStack(spacing: 12) {
                    if let ms = report.preprocessMs {
                        Text("ai.selfTest.timing.preprocess \(Int(ms))")
                    }
                    if let ms = report.inferenceMs {
                        Text("ai.selfTest.timing.inference \(Int(ms))")
                    }
                    if let ms = report.postprocessMs {
                        Text("ai.selfTest.timing.postprocess \(Int(ms))")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// 模型版本行：演示/未接入标识
private struct ModelRow: View {
    let model: MLModelInfoEntity

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(model.name)
                        .font(.subheadline.bold())
                    if model.isDemo {
                        Text("settings.modelDemoBadge")
                            .font(.caption2.bold())
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.orange.opacity(0.15), in: Capsule())
                    }
                }
                Text(model.version)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.installedAt == nil {
                Text("settings.modelNotInstalled")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("settings.modelInstalled")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .padding(.vertical, 2)
    }
}
