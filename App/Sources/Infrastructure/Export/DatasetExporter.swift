import Foundation
import SwiftData

/// 数据集导出编排：筛选 → 原始文件前置校验 → 复制导出 → CSV/Manifest → ZIP → 重读复核。
/// 失败语义：任何一步失败都**不触碰原始照片**；本次生成的半成品文件被清理，
/// 之前的导出文件保留（每次导出写独立时间戳子目录）。
@MainActor
enum DatasetExporter {
    enum Mode: String, CaseIterable, Sendable {
        case training        // 正式训练集：仅 isExportable
        case qualityAnalysis // 质量分析：仅不合格
        case full            // 全量（非训练）

        var manifestKind: DatasetManifest.Kind {
            switch self {
            case .training: .training
            case .qualityAnalysis: .qualityAnalysis
            case .full: .full
            }
        }
    }

    enum ExportError: Error, Equatable {
        case noImagesSelected
        case originalFileMissing(String)
        case integrityFailed([String])
    }

    struct ExportOutput {
        var exportDirectory: URL
        var zipURL: URL
        var manifest: DatasetManifest
        var imageCount: Int
    }

    /// 执行导出。
    /// - Parameters:
    ///   - entities: 全部采集图片实体（调用方 @Query 快照）
    ///   - batchID: nil = 全部批次；否则仅该批次
    ///   - partIDRaw: nil = 全部零件；否则仅该零件
    ///   - mode: 数据集类型
    static func export(
        entities: [CaptureImageEntity],
        batchID: String?,
        partIDRaw: String?,
        mode: Mode
    ) throws -> ExportOutput {
        // 1) 筛选 + 模式规则（来源白名单是硬门槛，Demo/未知来源在导出层被拒绝）
        var selected = entities
        if let batchID {
            selected = selected.filter { $0.batchID == batchID }
        }
        if let partIDRaw {
            selected = selected.filter { $0.partIDRaw == partIDRaw }
        }
        selected = selected.filter { ExportIntegrityChecker.trustedSources.contains($0.sourceRaw) }
        switch mode {
        case .training:
            selected = selected.filter { $0.isExportable }
        case .qualityAnalysis:
            selected = selected.filter { $0.qualityRaw != "pass" }
        case .full:
            break
        }
        guard !selected.isEmpty else {
            throw ExportError.noImagesSelected
        }

        // 2) 原始文件前置校验（存在/大小>0/哈希匹配）——任何缺失立即中止，不产生任何导出文件
        for entity in selected {
            let verification = CollectionImageStore.shared.verifyFile(
                relativePath: entity.imageRelativePath,
                expectedSHA256: entity.sha256Hex
            )
            guard verification.exists, verification.size > 0, verification.hashMatches else {
                throw ExportError.originalFileMissing(entity.imageRelativePath)
            }
        }

        // 3) 导出目录（独立时间戳子目录；已存在导出不受影响）
        let batchKey = batchID ?? "ALL"
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let runDir = CollectionPaths.exportsDirectory(batchID: batchKey)
            .appendingPathComponent(formatter.string(from: Date()), isDirectory: true)
        let imagesDir = runDir.appendingPathComponent("images", isDirectory: true)
        let fileManager = FileManager.default
        var createdPaths: [URL] = []

        do {
            try fileManager.createDirectory(at: imagesDir, withIntermediateDirectories: true)
            createdPaths.append(runDir)

            // 复制图片（copy 绝不 move，原图保持原位）
            var entries: [DatasetManifest.ImageEntry] = []
            var rows: [CollectionCSVRow] = []
            for entity in selected {
                let source = CollectionImageStore.shared.url(forRelativePath: entity.imageRelativePath)
                let destination = imagesDir.appendingPathComponent("\(entity.imageID).jpg")
                try fileManager.copyItem(at: source, to: destination)
                createdPaths.append(destination)

                let sourceBytes = (try? Data(contentsOf: source).count) ?? 0
                entries.append(DatasetManifest.ImageEntry(
                    imageID: entity.imageID,
                    sha256Hex: entity.sha256Hex,
                    fileSizeBytes: sourceBytes,
                    relativePath: "images/\(entity.imageID).jpg",
                    sourceRaw: entity.sourceRaw,
                    sourceConfirmed: entity.sourceConfirmed,
                    qualityRaw: entity.qualityRaw,
                    isDuplicate: entity.isDuplicate
                ))
                rows.append(CollectionCSVRow(entity: entity))
            }

            // 4) CSV + Manifest
            let csvURL = runDir.appendingPathComponent("metadata.csv")
            try MetadataCSVBuilder.build(rows: rows).write(to: csvURL)
            createdPaths.append(csvURL)

            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.timeZone = TimeZone(identifier: "UTC")
            let manifest = DatasetManifest(
                schemaVersion: DatasetManifest.currentSchemaVersion,
                datasetID: "DS-\(batchKey)-\(formatter.string(from: Date()))",
                kind: mode.manifestKind,
                exportTimestamp: isoFormatter.string(from: Date()),
                vehicleModel: selected.first?.vehicleModelCode ?? "",
                totalImages: entries.count,
                passCount: entries.filter { $0.qualityRaw == "pass" }.count,
                failCount: entries.filter { $0.qualityRaw != "pass" }.count,
                entries: entries
            )
            let manifestURL = runDir.appendingPathComponent("manifest.json")
            try DatasetManifest.encode(manifest).write(to: manifestURL)
            createdPaths.append(manifestURL)

            // 5) ZIP（STORED + CRC32，纯 Swift）
            var zipEntries: [MinimalZIPWriter.Entry] = entries.map {
                MinimalZIPWriter.Entry(
                    name: $0.relativePath,
                    data: (try? Data(contentsOf: runDir.appendingPathComponent($0.relativePath))) ?? Data()
                )
            }
            zipEntries.append(MinimalZIPWriter.Entry(name: "metadata.csv", data: try Data(contentsOf: csvURL)))
            zipEntries.append(MinimalZIPWriter.Entry(name: "manifest.json", data: try DatasetManifest.encode(manifest)))
            let zipURL = runDir.appendingPathComponent("dataset.zip")
            try MinimalZIPWriter.archive(entries: zipEntries).write(to: zipURL)
            createdPaths.append(zipURL)

            // 6) 重读 ZIP 逐文件复核（CRC32/大小/SHA-256）——覆盖 ZIP 内**全部**条目
            // （图片 + metadata.csv + manifest.json），不通过即拒绝标记成功
            var expected: [(name: String, sha256Hex: String, size: Int)] = entries.map {
                (name: $0.relativePath, sha256Hex: $0.sha256Hex, size: $0.fileSizeBytes)
            }
            let csvData = try Data(contentsOf: csvURL)
            expected.append((name: "metadata.csv", sha256Hex: SHA256Util.hex(csvData), size: csvData.count))
            let manifestData = try DatasetManifest.encode(manifest)
            expected.append((name: "manifest.json", sha256Hex: SHA256Util.hex(manifestData), size: manifestData.count))
            let failures = MinimalZIPReader.verify(try Data(contentsOf: zipURL), against: expected)
            guard failures.isEmpty else {
                throw ExportError.integrityFailed(failures)
            }

            return ExportOutput(
                exportDirectory: runDir,
                zipURL: zipURL,
                manifest: manifest,
                imageCount: entries.count
            )
        } catch {
            // 清理本次半成品（倒序删除，仅本次创建的路径；原始照片与既往导出不动）
            for path in createdPaths.reversed() {
                try? fileManager.removeItem(at: path)
            }
            if let error = error as? ExportError {
                throw error
            }
            throw ExportError.integrityFailed([error.localizedDescription])
        }
    }
}
