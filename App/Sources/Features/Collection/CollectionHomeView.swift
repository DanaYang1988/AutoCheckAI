import SwiftUI
import SwiftData

/// 采集首页：批次管理（新建/统计/进入拍摄/浏览/安全删除）。
struct CollectionHomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CaptureBatchEntity.createdAt, order: .reverse) private var batches: [CaptureBatchEntity]
    @Query private var allImages: [CaptureImageEntity]
    @Query(sort: \VehicleModelEntity.code) private var vehicles: [VehicleModelEntity]

    @State private var showCreateSheet = false
    @State private var showExportSheet = false
    @State private var newBatchName = ""
    @State private var newBatchVehicle = "BJ7"

    var body: some View {
        List {
            Section {
                if batches.isEmpty {
                    Text("collection.noBatches")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(batches) { batch in
                        NavigationLink(value: batch) {
                            batchRow(batch)
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                confirmDelete(batch)
                            } label: {
                                Text("collection.deleteBatch")
                            }
                            Button {
                                openBrowser(for: batch.batchID)
                            } label: {
                                Text("collection.browse")
                            }
                            .tint(AppTheme.primary)
                        }
                    }
                }
            } footer: {
                Text("collection.homeFooter")
            }
        }
        .themeBackground()
        .navigationTitle("collection.home")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showExportSheet = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showExportSheet) {
            ExportView()
        }
        .navigationDestination(for: CaptureBatchEntity.self) { batch in
            BatchCaptureView(batch: batch)
        }
        .navigationDestination(isPresented: $showBrowser) {
            ImageBrowserView(batchID: imageBrowserRoute)
        }
        .sheet(isPresented: $showCreateSheet) {
            createBatchSheet
        }
        .confirmationDialog(
            "collection.deleteBatch",
            isPresented: $pendingDeletePresented,
            presenting: pendingDelete
        ) { batch in
            Button("collection.deleteBatch", role: .destructive) {
                deleteBatch(batch)
            }
        } message: { batch in
            Text(deleteWarningText(for: batch))
        }
    }

    // MARK: - 行

    private func batchRow(_ batch: CaptureBatchEntity) -> some View {
        let stats = stats(for: batch)
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(batch.name.isEmpty ? batch.batchID : batch.name)
                    .font(.subheadline.bold())
                    .foregroundStyle(AppTheme.primaryDark)
                Text("collection.batchCounts \(stats.total) \(stats.pass) \(stats.fail)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if batchHasExports(batch) {
                Text("collection.exportedBadge")
                    .font(.caption2.bold())
                    .statusBadge(AppTheme.ok)
            }
            Text(batch.createdAt, format: .dateTime.month().day().hour().minute())
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func stats(for batch: CaptureBatchEntity) -> (total: Int, pass: Int, fail: Int) {
        let images = allImages.filter { $0.batchID == batch.batchID }
        let pass = images.filter { $0.qualityRaw == "pass" }.count
        return (images.count, pass, images.count - pass)
    }

    private func batchHasExports(_ batch: CaptureBatchEntity) -> Bool {
        FileManager.default.fileExists(atPath: CollectionPaths.exportsDirectory(batchID: batch.batchID).path)
    }

    // MARK: - 新建批次

    private var createBatchSheet: some View {
        NavigationStack {
            Form {
                Section("collection.newBatch") {
                    TextField("collection.batchName", text: $newBatchName)
                    Picker("collection.vehicle", selection: $newBatchVehicle) {
                        ForEach(vehicles) { vehicle in
                            Text(vehicle.code).tag(vehicle.code)
                        }
                    }
                }
            }
            .navigationTitle("collection.newBatch")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { showCreateSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.ok") {
                        createBatch()
                        showCreateSheet = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func createBatch() {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let batchID = "B-\(formatter.string(from: Date()))"
        do {
            try CollectionUniqueGuard.ensureBatchIDAvailable(batchID, context: modelContext)
        } catch {
            return // 同秒重复创建概率极低，静默跳过
        }
        modelContext.insert(CaptureBatchEntity(
            batchID: batchID,
            name: newBatchName.trimmingCharacters(in: .whitespaces),
            vehicleModelCode: newBatchVehicle
        ))
        try? modelContext.save()
        newBatchName = ""
    }

    // MARK: - 删除（安全确认）

    @State private var pendingDelete: CaptureBatchEntity?
    @State private var pendingDeletePresented = false

    private func confirmDelete(_ batch: CaptureBatchEntity) {
        pendingDelete = batch
        pendingDeletePresented = true
    }

    private func deleteWarningText(for batch: CaptureBatchEntity) -> String {
        let stats = stats(for: batch)
        var text = String.localizedStringWithFormat(
            NSLocalizedString("collection.deleteBatchMessage", comment: ""),
            stats.total
        )
        if batchHasExports(batch) {
            text += " " + NSLocalizedString("collection.deleteBatchExportsKept", comment: "")
        }
        return text
    }

    private func deleteBatch(_ batch: CaptureBatchEntity) {
        let result = CollectionBatchDeleter.delete(batch: batch, context: modelContext)
        print("[AutoCheckAI] 批次 \(batch.batchID) 删除：图片文件 \(result.deletedImageFiles)，缺失 \(result.missingFiles)，导出保留 \(result.hasExports)")
    }

    // MARK: - 浏览跳转

    @State private var imageBrowserRoute: String?
    @State private var showBrowser = false

    // 从 swipe 动作跳转浏览页
    private func openBrowser(for batchID: String) {
        imageBrowserRoute = batchID
        showBrowser = true
    }
}
