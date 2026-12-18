import SwiftUI
import SwiftData

/// 图片浏览：筛选（零件/角度/质量/批次）、缩略图网格、详情预览、删除（二次确认）。
struct ImageBrowserView: View {
    /// nil = 全部批次
    let batchID: String?

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CaptureImageEntity.capturedAt, order: .reverse) private var allImages: [CaptureImageEntity]

    @State private var partFilter: String? = nil
    @State private var angleFilter: CaptureViewAngle? = nil
    @State private var qualityFilter = 0 // 0 全部 / 1 仅合格 / 2 仅不合格
    @State private var previewImage: CaptureImageEntity?

    private var filteredImages: [CaptureImageEntity] {
        allImages.filter { image in
            if let batchID, image.batchID != batchID { return false }
            if let partFilter, image.partIDRaw != partFilter { return false }
            if let angleFilter, image.viewAngleRaw != angleFilter.rawValue { return false }
            switch qualityFilter {
            case 1: return image.qualityRaw == "pass"
            case 2: return image.qualityRaw != "pass"
            default: return true
            }
        }
    }

    private var allParts: [String] {
        Array(Set(allImages.map(\.partIDRaw))).sorted()
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            if filteredImages.isEmpty {
                ContentUnavailableView("collection.noImages", systemImage: "photo.on.rectangle")
                    .themeBackground()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                        ForEach(filteredImages) { image in
                            thumbnail(image)
                                .onTapGesture { previewImage = image }
                        }
                    }
                    .padding(8)
                }
                .themeBackground()
            }
        }
        .navigationTitle("collection.browse")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $previewImage) { image in
            ImageDetailView(image: image)
        }
    }

    // MARK: - 筛选条

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // 零件
                Menu {
                    Button("collection.allParts") { partFilter = nil }
                    ForEach(allParts, id: \.self) { part in
                        Button(part) { partFilter = part }
                    }
                } label: {
                    filterChip(partFilter ?? "collection.allParts")
                }
                // 角度
                Menu {
                    Button("collection.allAngles") { angleFilter = nil }
                    ForEach(CaptureViewAngle.allCases, id: \.self) { angle in
                        Button(LocalizedStringKey("collection.angle.\(angle.rawValue)")) { angleFilter = angle }
                    }
                } label: {
                    filterChip(angleFilter.map { "collection.angle.\($0.rawValue)" } ?? "collection.allAngles")
                }
                // 质量
                Picker("collection.filterQuality", selection: $qualityFilter) {
                    Text("collection.qualityAll").tag(0)
                    Text("collection.qualityPassOnly").tag(1)
                    Text("collection.qualityFailOnly").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color.white)
    }

    /// 入参为 key 字符串（零件 ID 是动态值，非字面量不能隐式转 LocalizedStringKey）
    private func filterChip(_ key: String) -> some View {
        Text(LocalizedStringKey(key))
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(AppTheme.primaryLight, in: Capsule())
    }

    // MARK: - 缩略图

    private func thumbnail(_ image: CaptureImageEntity) -> some View {
        let url = CollectionImageStore.shared.url(forRelativePath: image.imageRelativePath)
        return ZStack(alignment: .bottomLeading) {
            if let uiImage = UIImage(contentsOfFile: url.path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 100, height: 100)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(AppTheme.primaryLight)
                    .frame(width: 100, height: 100)
                    .overlay(Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary))
            }
            HStack(spacing: 3) {
                if image.qualityRaw != "pass" {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(AppTheme.review)
                }
                if image.isDuplicate {
                    Text("collection.duplicateShort")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .background(AppTheme.demo, in: Capsule())
                }
                if image.sourceRaw != "device" {
                    Text("collection.importedShort")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .background(.gray, in: Capsule())
                }
            }
            .padding(4)
        }
        .frame(width: 100, height: 100)
    }
}

/// 图片详情：大图 + 元数据 + 删除（二次确认）。
private struct ImageDetailView: View {
    let image: CaptureImageEntity

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    let url = CollectionImageStore.shared.url(forRelativePath: image.imageRelativePath)
                    if let uiImage = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 380)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        detailRow("collection.part", image.partIDRaw)
                        detailRow("collection.sampleID", image.physicalSampleID)
                        detailRow("collection.vehicle", image.vehicleModelCode)
                        detailRow("collection.angle", LocalizedStringKey("collection.angle.\(image.viewAngleRaw)"))
                        detailRow("collection.lighting", LocalizedStringKey("collection.lighting.\(image.lightingConditionRaw)"))
                        detailRow("collection.capturedAt", Text(image.capturedAt, format: .dateTime.year().month().day().hour().minute().second()))
                        detailRow("collection.quality", Text(image.qualityRaw))
                        detailRow("collection.source", Text(image.sourceRaw))
                        detailRow("collection.sharpness", Text(String(format: "%.0f", image.sharpnessScore)))
                        detailRow("collection.batch", image.batchID)
                        detailRow("collection.imagePath", image.imageRelativePath)
                        if image.isDuplicate, let dup = image.duplicateOfImageID {
                            detailRow("collection.duplicateOf", dup)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                }
                .padding(.vertical)
            }
            .navigationTitle(image.imageID)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("collection.deleteImage", role: .destructive) {
                        confirmDelete = true
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("common.close") { dismiss() }
                }
            }
            .confirmationDialog("collection.deleteImageMessage", isPresented: $confirmDelete) {
                Button("collection.deleteImage", role: .destructive) {
                    // 删除：实体 + 图片文件（原始数据删除为显式用户操作；导出文件不受影响）
                    try? CollectionImageStore.shared.deleteFile(relativePath: image.imageRelativePath)
                    modelContext.delete(image)
                    try? modelContext.save()
                    dismiss()
                }
            }
        }
    }

    private func detailRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 90, alignment: .leading)
            Text(value)
                .font(.caption)
                .foregroundStyle(AppTheme.primaryDark)
            Spacer()
        }
    }

    private func detailRow(_ label: LocalizedStringKey, _ value: LocalizedStringKey) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 90, alignment: .leading)
            Text(value)
                .font(.caption)
                .foregroundStyle(AppTheme.primaryDark)
            Spacer()
        }
    }

    private func detailRow(_ label: LocalizedStringKey, _ value: Text) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 90, alignment: .leading)
            value
                .font(.caption)
                .foregroundStyle(AppTheme.primaryDark)
            Spacer()
        }
    }
}
