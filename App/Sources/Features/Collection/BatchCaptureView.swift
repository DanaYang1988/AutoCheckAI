import PhotosUI
import SwiftUI
import SwiftData
import AutoCheckCore

/// 连拍界面：零件→样本编号→视角→光照 → 相机连续拍摄 → 即时质量留痕。
/// iPhone（竖屏）/ iPad（横屏分栏）自适应。
struct BatchCaptureView: View {
    let batch: CaptureBatchEntity

    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Query(sort: \PartEntity.partIDRaw) private var allParts: [PartEntity]

    @State private var vm: CollectionCaptureViewModel?
    @State private var captureTrigger = 0
    @State private var focusPoint: CGPoint?
    @State private var zoomFactor: CGFloat = 1
    @State private var pickerItem: PhotosPickerItem?

    private var batchParts: [PartEntity] {
        allParts.filter { $0.vehicleModels.contains { $0.code == batch.vehicleModelCode } }
    }

    private var suggestedSamples: [String] {
        // 该零件已登记的实物样本编号（@Query 数据量小，内存过滤）
        allSamples.filter { $0.partIDRaw == vm?.selectedPartIDRaw }.map(\.sampleID)
    }

    @Query(sort: \PhysicalSampleEntity.sampleID) private var allSamples: [PhysicalSampleEntity]

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                // iPad：左相机 2/3 + 右控制面板 1/3
                HStack(spacing: 0) {
                    cameraArea
                        .frame(maxWidth: .infinity)
                    controlPanel
                        .frame(width: 340)
                        .background(AppTheme.primaryLight.opacity(0.4))
                }
            } else {
                // iPhone：相机 + 底部滚动面板
                VStack(spacing: 0) {
                    cameraArea
                    controlPanel
                        .frame(maxHeight: 300)
                }
            }
        }
        .themeBackground()
        .navigationTitle(batch.name.isEmpty ? batch.batchID : batch.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if vm == nil {
                vm = CollectionCaptureViewModel(batchID: batch.batchID, vehicleModelCode: batch.vehicleModelCode)
            }
        }
        .alert("error.title", isPresented: Binding(
            get: { vm?.errorMessageKey != nil },
            set: { if !$0 { vm?.errorMessageKey = nil } }
        )) {
            Button("common.ok", role: .cancel) { vm?.errorMessageKey = nil }
        } message: {
            if let key = vm?.errorMessageKey {
                Text(LocalizedStringKey(key))
            }
        }
    }

    // MARK: - 相机区（复用 CameraService/CameraView 与检测链路同款组件）

    @ViewBuilder
    private var cameraArea: some View {
        ZStack {
            #if targetEnvironment(simulator)
            PhotosPicker(selection: $pickerItem, matching: .images) {
                ContentUnavailableView {
                    Label("capture.simulatorHint", systemImage: "photo.on.rectangle")
                } description: {
                    Text("capture.simulatorHintDetail")
                }
            }
            .onChange(of: pickerItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        await MainActor.run { handleCapture(data, source: .imported) }
                    }
                }
            }
            #else
            CameraView(
                captureTrigger: $captureTrigger,
                focusPoint: $focusPoint,
                zoomFactor: $zoomFactor,
                onCapture: { data in handleCapture(data, source: .device) }
            )
            #endif

            // 上次拍摄结果横幅
            if let qualityRaw = vm?.lastQualityRaw {
                VStack {
                    Spacer()
                    lastResultBanner(qualityRaw)
                }
            }
        }
    }

    private func lastResultBanner(_ qualityRaw: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: qualityRaw == "pass" ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            Text(qualityRaw == "pass"
                 ? "collection.qualityPass"
                 : "collection.qualityFail \(qualityRaw.replacingOccurrences(of: "fail:", with: ""))")
                .lineLimit(1)
            if vm?.lastWasDuplicate == true {
                Text("collection.duplicate")
                    .font(.caption2.bold())
                    .statusBadge(AppTheme.demo)
            }
        }
        .font(.caption.bold())
        .foregroundStyle(qualityRaw == "pass" ? AppTheme.ok : AppTheme.review)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.white.opacity(0.9), in: Capsule())
        .padding(.bottom, 8)
    }

    // MARK: - 控制面板

    private var controlPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // 零件选择
                VStack(alignment: .leading, spacing: 4) {
                    Text("collection.part").font(.caption.bold()).foregroundStyle(.secondary)
                    Menu {
                        ForEach(batchParts) { part in
                            Button(part.nameZh + " (\(part.partIDRaw))") {
                                vm?.selectedPartIDRaw = part.partIDRaw
                            }
                        }
                    } label: {
                        HStack {
                            Text(vm?.selectedPartIDRaw ?? "collection.partPlaceholder")
                                .foregroundStyle(vm?.selectedPartIDRaw == nil ? .secondary : AppTheme.primaryDark)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                        }
                        .padding(10)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(AppTheme.cardBorder, lineWidth: 1))
                    }
                }

                // 实物样本编号（输入或点选已有）
                VStack(alignment: .leading, spacing: 4) {
                    Text("collection.sampleID").font(.caption.bold()).foregroundStyle(.secondary)
                    TextField("collection.samplePlaceholder", text: Binding(
                        get: { vm?.sampleIDText ?? "" },
                        set: { vm?.sampleIDText = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    if !suggestedSamples.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(suggestedSamples, id: \.self) { sample in
                                    Button {
                                        vm?.sampleIDText = sample
                                    } label: {
                                        Text(sample)
                                            .font(.caption2)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(AppTheme.primaryLight, in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                }

                // 视角
                VStack(alignment: .leading, spacing: 4) {
                    Text("collection.angle").font(.caption.bold()).foregroundStyle(.secondary)
                    Picker("collection.angle", selection: Binding(
                        get: { vm?.viewAngle ?? .front },
                        set: { vm?.viewAngle = $0 }
                    )) {
                        ForEach(CaptureViewAngle.allCases, id: \.self) { angle in
                            Text(LocalizedStringKey("collection.angle.\(angle.rawValue)")).tag(angle)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // 光照
                VStack(alignment: .leading, spacing: 4) {
                    Text("collection.lighting").font(.caption.bold()).foregroundStyle(.secondary)
                    Picker("collection.lighting", selection: Binding(
                        get: { vm?.lighting ?? .indoorLED },
                        set: { vm?.lighting = $0 }
                    )) {
                        ForEach(CaptureLightingCondition.allCases, id: \.self) { condition in
                            Text(LocalizedStringKey("collection.lighting.\(condition.rawValue)")).tag(condition)
                        }
                    }
                    .pickerStyle(.menu)
                }

                // 来源确认（仅相册导入显示）
                #if targetEnvironment(simulator)
                Toggle("collection.sourceConfirm", isOn: Binding(
                    get: { vm?.sourceConfirmed ?? false },
                    set: { vm?.sourceConfirmed = $0 }
                ))
                .font(.caption)
                #endif

                // 快门
                #if !targetEnvironment(simulator)
                Button {
                    captureTrigger += 1
                } label: {
                    Label("collection.shutter", systemImage: "camera")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(PrimaryActionButtonStyle())
                #endif
            }
            .padding(16)
        }
    }

    // MARK: - 拍摄处理

    private func handleCapture(_ data: Data, source: CaptureSource) {
        guard let image = UIImage(data: data) else {
            vm?.errorMessageKey = "error.imageProcessing"
            return
        }
        vm?.processCapture(imageData: data, image: image, source: source, context: modelContext)
    }
}
