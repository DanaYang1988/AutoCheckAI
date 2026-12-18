import CryptoKit
import Foundation

/// 导出完整性检查（纯逻辑 + 文件系统，CI 可测）。
/// 规则分层：结构一致性 → 按数据集类型的内容规则 → 文件级（存在/大小/SHA-256）→ 重复检测。
enum ExportIntegrityChecker {
    struct CheckResult: Equatable {
        var ok: Bool
        var failures: [String]
    }

    /// 可信来源白名单（Demo/未知来源一律拒绝——采集体系本无 demo 来源，
    /// 此白名单是导出层的最后一道防线）
    static let trustedSources: Set<String> = ["device", "imported"]

    /// 检查导出目录（manifest + CSV + 图片文件）的完整性。
    /// - Parameters:
    ///   - directory: 导出目录（含 manifest.json/metadata.csv/images/）
    ///   - manifest: 已解析的清单
    static func checkExportDirectory(at directory: URL, manifest: DatasetManifest) -> CheckResult {
        var failures: [String] = []

        // 1) 结构一致性
        guard manifest.schemaVersion == DatasetManifest.currentSchemaVersion else {
            failures.append("schema_version 不匹配：\(manifest.schemaVersion)")
            return CheckResult(ok: false, failures: failures)
        }
        if !manifest.countsConsistent {
            failures.append("清单计数不一致（total/pass/fail vs entries）")
        }

        // 2) 按类型的内容规则
        for entry in manifest.entries {
            if !trustedSources.contains(entry.sourceRaw) {
                failures.append("不可信来源：\(entry.imageID) source=\(entry.sourceRaw)")
            }
            switch manifest.kind {
            case .training:
                if entry.qualityRaw != "pass" {
                    failures.append("正式训练集混入不合格图片：\(entry.imageID) quality=\(entry.qualityRaw)")
                }
                if entry.isDuplicate {
                    failures.append("正式训练集混入重复图片：\(entry.imageID)")
                }
                if entry.sourceRaw == "imported" && !entry.sourceConfirmed {
                    failures.append("正式训练集混入未确认的导入图片：\(entry.imageID)")
                }
            case .qualityAnalysis:
                if entry.qualityRaw == "pass" {
                    failures.append("质量分析集混入合格图片：\(entry.imageID)")
                }
            case .full:
                break // 全量无质量限制，仅来源白名单
            }
        }

        // 3) 文件级：存在 / 大小 / SHA-256
        var seenHashes = Set<String>()
        for entry in manifest.entries {
            let url = directory.appendingPathComponent(entry.relativePath)
            guard let data = try? Data(contentsOf: url) else {
                failures.append("图片文件缺失：\(entry.relativePath)")
                continue
            }
            if data.count != entry.fileSizeBytes {
                failures.append("大小不匹配：\(entry.relativePath) 期望 \(entry.fileSizeBytes) 实际 \(data.count)")
            }
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if hash != entry.sha256Hex {
                failures.append("SHA-256 不匹配：\(entry.relativePath)")
            }
            // 4) 重复哈希
            if !seenHashes.insert(hash).inserted {
                failures.append("重复图片（哈希相同）：\(entry.relativePath)")
            }
        }

        // 5) CSV 行数一致
        let csvURL = directory.appendingPathComponent("metadata.csv")
        if let csvData = try? Data(contentsOf: csvURL) {
            let rowCount = MetadataCSVBuilder.dataRowCount(from: csvData)
            if rowCount != manifest.entries.count {
                failures.append("CSV 行数 \(rowCount) 与图片数量 \(manifest.entries.count) 不一致")
            }
        } else {
            failures.append("metadata.csv 缺失")
        }

        return CheckResult(ok: failures.isEmpty, failures: failures)
    }
}
