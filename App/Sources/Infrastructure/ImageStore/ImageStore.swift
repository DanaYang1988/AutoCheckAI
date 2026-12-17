import Foundation

/// 图片落盘管理：原图/缩略图存 Application Support/AutoCheckAI/{Inspections,Thumbnails}/，
/// DB 只存相对路径（iOS 每次重装 App 容器 UUID 变化，绝对路径必断）。
enum ImageStoreError: Error {
    case directoryCreationFailed
    case writeFailed
}

@MainActor
final class ImageStore: @unchecked Sendable {
    static let shared = ImageStore()

    private let fileManager = FileManager.default

    private init() {}

    var baseDirectory: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return appSupport.appendingPathComponent("AutoCheckAI", isDirectory: true)
    }

    var inspectionsDirectory: URL { baseDirectory.appendingPathComponent("Inspections", isDirectory: true) }
    var thumbnailsDirectory: URL { baseDirectory.appendingPathComponent("Thumbnails", isDirectory: true) }

    private func ensureDirectories() throws {
        try fileManager.createDirectory(at: inspectionsDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
    }

    /// 保存检测原图（JPEG Data），返回相对路径如 "Inspections/<uuid>.jpg"
    func saveInspectionImage(_ data: Data, id: UUID) throws -> String {
        try ensureDirectories()
        let url = inspectionsDirectory.appendingPathComponent("\(id.uuidString).jpg")
        guard fileManager.createFile(atPath: url.path, contents: data) else {
            throw ImageStoreError.writeFailed
        }
        return "Inspections/\(id.uuidString).jpg"
    }

    /// 保存缩略图（最长边 400px 的 JPEG Data）
    func saveThumbnail(_ data: Data, id: UUID) throws -> String {
        try ensureDirectories()
        let url = thumbnailsDirectory.appendingPathComponent("\(id.uuidString).jpg")
        guard fileManager.createFile(atPath: url.path, contents: data) else {
            throw ImageStoreError.writeFailed
        }
        return "Thumbnails/\(id.uuidString).jpg"
    }

    /// 相对路径 → 绝对 URL（运行时解析，不落库绝对路径）
    func url(forRelativePath relativePath: String) -> URL {
        baseDirectory.appendingPathComponent(relativePath)
    }

    /// 删除某条记录的图片文件（删除历史记录时级联调用）
    func deleteFiles(relativePaths: [String?]) throws {
        for path in relativePaths.compactMap({ $0 }) {
            let url = url(forRelativePath: path)
            if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
        }
    }
}
