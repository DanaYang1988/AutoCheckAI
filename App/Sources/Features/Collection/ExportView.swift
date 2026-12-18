import SwiftUI
import SwiftData

/// 数据集导出：范围选择（批次/零件/类型）→ 导出 → 完整性复核 → 系统分享。
/// 分享面板仅在导出成功（ZIP 复核通过）后可用。
struct ExportView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CaptureBatchEntity.createdAt, order: .reverse) private var batches: [CaptureBatchEntity]
    @Query private var allImages: [CaptureImageEntity]

    @State private var selectedBatchKey: String = "ALL"
    @State private var partFilter: String = "ALL"
    @State private var mode: DatasetExporter.Mode = .training
    @State private var isExporting = false
    @State private var exportResult: DatasetExporter.ExportOutput?
    @State private var errorMessage: String?

    private var allParts: [String] {
        Array(Set(allImages.map(\.partIDRaw))).sorted()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("collection.export.scope") {
                    Picker("collection.batch", selection: $selectedBatchKey) {
                        Text("collection.allBatches").tag("ALL")
                        ForEach(batches) { batch in
                            Text(batch.name.isEmpty ? batch.batchID : batch.name).tag(batch.batchID)
                        }
                    }
                    Picker("collection.part", selection: $partFilter) {
                        Text("collection.allParts").tag("ALL")
                        ForEach(allParts, id: \.self) { part in
                            Text(part).tag(part)
                        }
                    }
                }

                Section("collection.export.mode") {
                    Picker("collection.export.mode", selection: $mode) {
                        Text("collection.export.mode.training").tag(DatasetExporter.Mode.training)
                        Text("collection.export.mode.qualityAnalysis").tag(DatasetExporter.Mode.qualityAnalysis)
                        Text("collection.export.mode.full").tag(DatasetExporter.Mode.full)
                    }
                    .pickerStyle(.segmented)
                    Text(LocalizedStringKey(modeHintKey))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(AppTheme.ng)
                    }
                    Button {
                        runExport()
                    } label: {
                        if isExporting {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text("collection.export.run")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(PrimaryActionButtonStyle())
                    .disabled(isExporting)
                }
            }
            .navigationTitle("collection.export.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("common.close") { dismiss() }
                }
            }
            // 仅导出成功才显示分享面板（失败时原图与既往导出均不受影响）
            .sheet(item: Binding(
                get: { exportResult.map { ExportShareItem(url: $0.zipURL, title: $0.manifest.datasetID) } },
                set: { _ in exportResult = nil }
            )) { item in
                ShareSheet(items: [item.url])
            }
        }
    }

    private var modeHintKey: String {
        switch mode {
        case .training: "collection.export.mode.training.hint"
        case .qualityAnalysis: "collection.export.mode.qualityAnalysis.hint"
        case .full: "collection.export.mode.full.hint"
        }
    }

    private func runExport() {
        isExporting = true
        errorMessage = nil
        Task {
            do {
                let output = try DatasetExporter.export(
                    entities: allImages,
                    batchID: selectedBatchKey == "ALL" ? nil : selectedBatchKey,
                    partIDRaw: partFilter == "ALL" ? nil : partFilter,
                    mode: mode
                )
                exportResult = output
            } catch let error as DatasetExporter.ExportError {
                errorMessage = exportErrorMessage(error)
            } catch {
                errorMessage = error.localizedDescription
            }
            isExporting = false
        }
    }

    private func exportErrorMessage(_ error: DatasetExporter.ExportError) -> String {
        switch error {
        case .noImagesSelected:
            return NSLocalizedString("collection.export.noImages", comment: "")
        case .originalFileMissing(let path):
            return String(format: NSLocalizedString("collection.export.originalMissing", comment: ""), path)
        case .integrityFailed(let failures):
            return String(format: NSLocalizedString("collection.export.integrityFailed", comment: ""), failures.count)
        }
    }
}

/// 分享项（sheet item 包装）
private struct ExportShareItem: Identifiable {
    let id = UUID()
    var url: URL
    var title: String
}

/// 系统分享面板（UIActivityViewController 包装）。
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
