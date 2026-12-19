import Foundation
import SwiftData
import Vision

/// 轮廓比对检测（零训练真实算法）：
/// 现场照片轮廓 ↔ 标准样张轮廓，用 Hu 不变矩计算形状相似度并判定。
/// 适用于相似件区分与外形差异检测（协议第 3 条相似件场景）。
/// 注意：这是真实算法比对，不是演示脚本——结果页显示相似度数值。
struct ReferenceMatchService: Sendable {
    /// 从图像提取轮廓点（同步实现：Vision 的 perform 本身是同步 API，
    /// 避免 CVPixelBuffer 跨 async 边界的 Sendable 数据竞争诊断）。
    /// 轮廓选择策略见 ContourSelector——直接"取最大轮廓"会抓到背景噪点（轮廓乱码）。
    static func extractContourPoints(from pixelBuffer: CVPixelBuffer) throws -> [CGPoint] {
        let request = VNDetectContoursRequest()
        request.contrastAdjustment = 1.8
        request.detectsDarkOnLight = true
        request.maximumImageDimension = 1024
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        try handler.perform([request])
        let contours = (request.results ?? []).map { observation in
            AIContour(
                normalizedPoints: observation.normalizedPath.points(),
                pointCount: observation.contourCount,
                aspectRatio: 1
            )
        }
        guard let selected = ContourSelector.selectPartContour(from: contours) else {
            throw AIInferenceError.inferenceFailed("未提取到有效轮廓（请保证零件完整、背景干净）")
        }
        return selected
    }

    /// 样张轮廓点（JSON 存取）
    static func encodePoints(_ points: [CGPoint]) -> String {
        let array = points.map { [$0.x, $0.y] }
        let data = try! JSONSerialization.data(withJSONObject: array)
        return String(data: data, encoding: .utf8)!
    }

    static func decodePoints(_ json: String) -> [CGPoint] {
        guard let data = json.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[Double]] else {
            return []
        }
        return array.map { CGPoint(x: $0[0], y: $0[1]) }
    }

    /// 比对：现场轮廓 vs 样张轮廓 → 相似度与判定
    static func match(detectionPoints: [CGPoint], referencePoints: [CGPoint]) -> (similarity: Double, verdict: ReferenceMatchVerdict) {
        let reference = HuMoments(points: referencePoints)
        let detection = HuMoments(points: detectionPoints)
        let similarity = detection.similarity(to: reference)
        return (similarity, ReferenceMatchRule.verdict(similarity: similarity))
    }
}

/// 轮廓选择策略（纯函数，可测）：
/// 从 Vision 返回的一堆轮廓（含背景噪点/阴影碎片）中选出"最像零件整体轮廓"的一条。
enum ContourSelector {
    /// - 过滤 1：轮廓点数量 ≥ 24（碎片噪点剔除）
    /// - 过滤 2：归一化包围盒面积 ∈ [0.06, 0.98]（太小=噪点，全屏=背景框）
    /// - 过滤 3：包围盒中心与画面中心距离 ≤ 0.30（零件应在画面中央附近）
    /// - 命中多条时取包围盒面积最大者
    static func selectPartContour(from contours: [AIContour]) -> [CGPoint]? {
        var best: (area: Double, points: [CGPoint])?
        for contour in contours {
            let points = contour.normalizedPoints
            guard points.count >= 24 else { continue }
            let xs = points.map(\.x)
            let ys = points.map(\.y)
            guard let minX = xs.min(), let maxX = xs.max(),
                  let minY = ys.min(), let maxY = ys.max() else { continue }
            let width = maxX - minX
            let height = maxY - minY
            let area = Double(width * height)
            guard area >= 0.06, area <= 0.98 else { continue }
            let centerX = (minX + maxX) / 2
            let centerY = (minY + maxY) / 2
            let offset = hypot(centerX - 0.5, centerY - 0.5)
            guard offset <= 0.30 else { continue }
            if best == nil || area > best!.area {
                best = (area, points)
            }
        }
        return best?.points
    }
}

/// 标准样张（零件标准照 + 轮廓点）。
@Model
final class ReferenceSampleEntity {
    @Attribute(.unique) var sampleID: String
    var partIDRaw: String
    var imageRelativePath: String
    /// 轮廓点 JSON（归一化坐标）
    var contourPointsJSON: String
    var createdAt: Date

    init(sampleID: String, partIDRaw: String, imageRelativePath: String, contourPointsJSON: String, createdAt: Date = Date()) {
        self.sampleID = sampleID
        self.partIDRaw = partIDRaw
        self.imageRelativePath = imageRelativePath
        self.contourPointsJSON = contourPointsJSON
        self.createdAt = createdAt
    }
}

/// 样张图片落盘（ReferenceSamples/，UUID 文件名不覆盖）。
@MainActor
final class ReferenceSampleStore: @unchecked Sendable {
    static let shared = ReferenceSampleStore()
    private let fileManager = FileManager.default
    private init() {}

    var samplesDirectory: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return appSupport.appendingPathComponent("AutoCheckAI", isDirectory: true)
            .appendingPathComponent("ReferenceSamples", isDirectory: true)
    }

    func saveImage(_ data: Data) throws -> String {
        try fileManager.createDirectory(at: samplesDirectory, withIntermediateDirectories: true)
        let fileName = "\(UUID().uuidString).jpg"
        let url = samplesDirectory.appendingPathComponent(fileName)
        guard !fileManager.fileExists(atPath: url.path) else {
            throw CollectionStoreError.fileAlreadyExists(fileName)
        }
        guard fileManager.createFile(atPath: url.path, contents: data) else {
            throw CollectionStoreError.writeFailed
        }
        return "ReferenceSamples/\(fileName)"
    }

    func url(forRelativePath relativePath: String) -> URL {
        samplesDirectory.deletingLastPathComponent().appendingPathComponent(relativePath)
    }
}
