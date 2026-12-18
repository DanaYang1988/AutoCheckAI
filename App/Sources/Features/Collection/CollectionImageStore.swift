import CryptoKit
import Foundation

/// 采集原图存储：UUID 文件名 + 不覆盖写 + SHA-256 计算。
/// 与检测图片（ImageStore/Inspections）目录隔离。
enum CollectionStoreError: Error, Equatable {
    case directoryCreationFailed
    case fileAlreadyExists(String)
    case writeFailed
}

@MainActor
final class CollectionImageStore: @unchecked Sendable {
    static let shared = CollectionImageStore()

    private let fileManager = FileManager.default
    private init() {}

    /// 采集原图目录：Application Support/AutoCheckAI/CaptureImages/
    var imagesDirectory: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return appSupport.appendingPathComponent("AutoCheckAI", isDirectory: true)
            .appendingPathComponent("CaptureImages", isDirectory: true)
    }

    private func ensureDirectory() throws {
        try fileManager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
    }

    /// 保存原始照片（JPEG Data）。
    /// - 文件名：默认 `<UUID>.jpg`；测试可注入固定文件名验证"不覆盖"保护
    /// - 返回：(相对路径, SHA-256 hex)
    func saveImage(_ data: Data, fileName: String? = nil) throws -> (relativePath: String, sha256Hex: String) {
        try ensureDirectory()
        let finalName = fileName ?? "\(UUID().uuidString).jpg"
        let url = imagesDirectory.appendingPathComponent(finalName)
        // 不覆盖保护：同名已存在（UUID 冲突，概率可忽略但必须防御）→ 抛错
        guard !fileManager.fileExists(atPath: url.path) else {
            throw CollectionStoreError.fileAlreadyExists(finalName)
        }
        guard fileManager.createFile(atPath: url.path, contents: data) else {
            throw CollectionStoreError.writeFailed
        }
        let hash = Self.sha256Hex(data)
        return ("CaptureImages/\(finalName)", hash)
    }

    /// 相对路径 → 绝对 URL
    func url(forRelativePath relativePath: String) -> URL {
        imagesDirectory.deletingLastPathComponent().appendingPathComponent(relativePath)
    }

    /// 删除单张图片文件（仅用户显式操作调用；批次删除与导出文件互不影响）
    func deleteFile(relativePath: String) throws {
        let url = url(forRelativePath: relativePath)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    /// 文件存在性 + 大小 + 哈希校验（导出完整性检查复用）。
    /// - Parameters:
    ///   - relativePath: 图片相对路径
    ///   - expectedSHA256: 期望哈希（数据库留痕值）
    /// - Returns: (存在, 大小字节, 哈希, 哈希是否匹配)
    func verifyFile(relativePath: String, expectedSHA256: String) -> (exists: Bool, size: Int, hash: String, hashMatches: Bool) {
        let url = url(forRelativePath: relativePath)
        guard let data = try? Data(contentsOf: url) else {
            return (false, 0, "", false)
        }
        let hash = Self.sha256Hex(data)
        return (true, data.count, hash, hash == expectedSHA256)
    }

    /// SHA-256 hex（CryptoKit，纯函数）。
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
