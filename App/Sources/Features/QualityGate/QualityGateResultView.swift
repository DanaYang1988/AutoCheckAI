import SwiftUI
import AutoCheckCore

/// 质量门结果页：指标数值 + 失败原因，引导重拍；
/// 提供"仍要检测"（结果强制标记复核并记录 imageQualityPoor，留痕追溯）。
struct QualityGateResultView: View {
    @Bindable var flow: InspectionFlowModel
    /// 返回相机重拍（父视图 pop）
    let onRetake: () -> Void
    /// 坚持继续检测（父视图 push preview）
    let onContinue: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                if let decision = flow.qualityDecision {
                    VStack(spacing: 12) {
                        Image(systemName: decision.verdict == .pass ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 56))
                            .foregroundStyle(decision.verdict == .pass ? .green : .orange)

                        Text(decision.verdict == .pass ? "quality.pass" : "quality.fail")
                            .font(.title2.bold())

                        let variance = decision.metrics.laplacianVariance.formatted(.number.precision(.fractionLength(1)))
                        let brightness = decision.metrics.meanBrightness.formatted(.number.precision(.fractionLength(1)))
                        let clipped = (decision.metrics.clippedPixelRatio * 100).formatted(.number.precision(.fractionLength(1)))
                        Text("quality.metrics \(variance) \(brightness) \(clipped)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        if !decision.failedMetrics.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(decision.failedMetrics, id: \.self) { metric in
                                    Label(metricKey(metric), systemImage: "xmark.circle")
                                        .font(.subheadline)
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                    .padding(.top, 40)
                }

                VStack(spacing: 12) {
                    Button {
                        onRetake()
                    } label: {
                        Text("quality.retake")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        onContinue()
                    } label: {
                        Text("quality.forceContinue")
                            .font(.subheadline)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal)
            }
            .padding()
        }
        .navigationTitle("quality.title")
    }

    private func metricKey(_ metric: QualityMetricKind) -> LocalizedStringKey {
        switch metric {
        case .blur: "quality.blur"
        case .tooDark: "quality.tooDark"
        case .tooBright: "quality.tooBright"
        }
    }
}
