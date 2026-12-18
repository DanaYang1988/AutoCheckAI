import Foundation

/// 按零件固定文件夹保存检测成像图（协议第 6 条：拍照成像图保存到固定文件夹内）。
/// 目录结构：Documents/DetectionImages/{PartID}/{yyyyMMdd-HHmmss}_{imageID}.jpg
/// 与采集原图（CaptureImages/）和检测记录（Inspections/）互不干扰；
/// 复制而非移动——原始记录图片保持原位。
enum DetectionImageFolder {
    /// 零件固定文件夹（base 参数供测试注入临时目录）
    static func directory(forPartID partID: String, base: URL? = nil) -> URL {
        let root = base ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return root
            .appendingPathComponent("DetectionImages", isDirectory: true)
            .appendingPathComponent(partID, isDirectory: true)
    }

    /// 把检测成像图复制到零件固定文件夹。
    /// - Parameters:
    ///   - partID: 零件号（扫码识别结果）
    ///   - imageID: 检测记录 ID（文件名去重）
    ///   - sourceURL: 原始记录图片绝对路径
    /// - Returns: 目标文件 URL
    @discardableResult
    static func saveCopy(partID: String, imageID: String, sourceURL: URL, base: URL? = nil) throws -> URL {
        let dir = directory(forPartID: partID, base: base)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let destination = dir.appendingPathComponent("\(formatter.string(from: Date()))_\(imageID).jpg")
        try FileManager.default.copyItem(at: sourceURL, to: destination)
        return destination
    }
}
