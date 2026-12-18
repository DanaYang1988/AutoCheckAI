import Foundation
import SwiftData

/// 批次删除安全策略：
/// - 实体级联删除（CaptureImageEntity 随批次消失）
/// - 图片文件逐个删除（显式操作，删除前可校验文件存在性）
/// - **Exports 导出目录绝不触碰**——已导出的 ZIP 不因原始批次删除而消失
enum CollectionBatchDeleter {
    struct DeleteResult {
        var deletedImageFiles: Int
        var missingFiles: Int
        var hasExports: Bool
    }

    @MainActor
    static func delete(batch: CaptureBatchEntity, context: ModelContext) -> DeleteResult {
        let imagePaths = batch.images.map(\.imageRelativePath)
        let hasExports = FileManager.default.fileExists(
            atPath: CollectionPaths.exportsDirectory(batchID: batch.batchID).path
        )

        var deleted = 0
        var missing = 0
        for path in imagePaths {
            let url = CollectionImageStore.shared.url(forRelativePath: path)
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
                deleted += 1
            } else {
                missing += 1
            }
        }

        // 实体级联删除（关系已声明 cascade）；导出目录不动
        context.delete(batch)
        try? context.save()

        return DeleteResult(deletedImageFiles: deleted, missingFiles: missing, hasExports: hasExports)
    }
}
