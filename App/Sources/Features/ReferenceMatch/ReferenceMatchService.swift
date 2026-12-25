import Foundation
import SwiftData
import UIKit
import Vision

/// 轮廓比对检测（零训练真实算法）：
/// 现场照片轮廓 ↔ 标准样张轮廓，用 Hu 不变矩计算形状相似度并判定。
/// 适用于相似件区分与外形差异检测（协议第 3 条相似件场景）。
/// 注意：这是真实算法比对，不是演示脚本——结果页显示相似度数值。
struct ReferenceMatchService: Sendable {
    /// 从图像提取轮廓点（同步实现）。
    /// 优先阈值分割描边（多候选打分选最优分量——工业件与背景对比明显时
    /// 远比 Vision 轮廓准确，真机"不能准确描边"的修复）；
    /// 分割失败退回 Vision 轮廓（选择器 + 最长子路径兜底）。
    static func extractContourPoints(from pixelBuffer: CVPixelBuffer, thresholdOffset: Float = 0) throws -> [CGPoint] {
        if let grid = ImageDiffEngine.luminanceGrid(from: pixelBuffer, size: 128),
           let outline = ObjectSegmenter.outline(fromGray: grid, width: 128, height: 128, thresholdOffset: thresholdOffset),
           outline.count >= 8 {
            return smoothOutline(outline)
        }

        let request = VNDetectContoursRequest()
        request.contrastAdjustment = 1.8
        request.detectsDarkOnLight = true
        request.maximumImageDimension = 1024
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        try handler.perform([request])
        let contours = (request.results ?? []).map { observation in
            VisionContourService.makeContour(observation: observation)
        }
        if let selected = ContourSelector.selectPartContour(from: contours) {
            return selected
        }
        // 兜底：真机照片分割质量参差，严格过滤可能全拒（真机"轮廓完全不能用"的根因之一）——
        // 退回"点数最多的子路径"作为轮廓，保证流程可用；判定仍由相似度阈值把关
        if let fallback = contours.map(\.normalizedPoints).filter({ $0.count >= 8 }).max(by: { $0.count < $1.count }) {
            return fallback
        }
        throw AIInferenceError.inferenceFailed("未提取到有效轮廓（请保证零件完整、背景干净）")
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

    // MARK: - 综合比对（轮廓 + 图像差异，主流程判定）

    /// 综合比对：轮廓 Hu 相似度 + 按轮廓框对齐的图像差异比对（可选限定检测区域）。
    /// 判定规则（参考设备同款语义，结果页展示）：
    /// - 差异分 = (1 - 综合相似度) × 1000，综合 = 0.4×轮廓 + 0.6×图像
    /// - 分数 ≥ 阈值（默认 400，每零件可调）→ 不合格
    /// - ≥ 0.6×阈值 → 复核；否则合格
    static func match(
        detectionImage: UIImage,
        sampleImage: UIImage,
        detectionPoints: [CGPoint],
        referencePoints: [CGPoint],
        regions: [CGRect] = [],
        thresholdScore: Int = 400,
        templateHoles: [HoleDetector.DetectedHole] = [],
        holeMinArea: Int = HoleDetector.defaultMinHoleArea,
        thresholdOffset: Int = 0
    ) -> ReferenceMatchOutcome {
        let contourSimilarity = HuMoments(points: detectionPoints).similarity(to: HuMoments(points: referencePoints))
        // 框选了检测区域 → 优先 NCC 模板区域匹配（真实照片离线评估：
        // 全局分割在杂乱背景下不稳定，区域图样匹配不受背景干扰）
        let diff: ImageDiffEngine.DiffResult
        if !regions.isEmpty,
           let nccResult = ImageDiffEngine.nccCompare(
            detectionImage: detectionImage, sampleImage: sampleImage, regions: regions
           ) {
            diff = nccResult
        } else {
            diff = ImageDiffEngine.compare(
                detectionImage: detectionImage, sampleImage: sampleImage,
                detectionPoints: detectionPoints, referencePoints: referencePoints,
                regions: regions
            )
        }
        let combined = 0.4 * contourSimilarity + 0.6 * diff.similarity
        let meanScore = max(0, (1 - combined) * 1000)
        // 差异分取整体均值分与最强差异块分的较大者：
        // 局部缺件/多件/遮挡只在个别块内显著，均值会被整体稀释（参考设备
        // "被盖住了就七八百判 NG" 的语义——局部强差异必须直接拉高分数）
        let score = max(meanScore, diff.peakScore)

        // 孔特征主动识别 + 模板比对（协议：开孔未开/多开孔/堵塞）。
        // 特征过滤多边形（检测画布归一化坐标）——周边不属于零件的东西剔除：
        // NCC 路径 = 模板轮廓按匹配偏移映射；否则 = 检测分割轮廓
        let contourFilter: [CGPoint]
        if let match = diff.nccMatch, let origin = diff.nccPatchOrigin {
            contourFilter = referencePoints.map { point in
                CGPoint(
                    x: (Double(match.x) + (point.x * 128 - Double(origin.x))) / 128.0,
                    y: (Double(match.y) + (point.y * 128 - Double(origin.y))) / 128.0
                )
            }
        } else {
            contourFilter = detectionPoints
        }
        let holeComparison = Self.holeComparison(
            for: detectionImage, templateHoles: templateHoles,
            minArea: holeMinArea, thresholdOffset: Float(thresholdOffset),
            contourFilter: contourFilter
        )

        var verdict = Self.verdict(score: score, thresholdScore: thresholdScore)
        if holeComparison.hasIssues {
            // 孔缺陷独立于分数强制降级：缺孔/多孔/堵孔 → NG，仅偏移 → 至少复核
            let hasSevere = holeComparison.issues.contains { issue in
                switch issue {
                case .missing, .extra, .blocked: return true
                case .offset: return false
                }
            }
            verdict = hasSevere ? .ng : (verdict == .ng ? .ng : .review)
        }

        return ReferenceMatchOutcome(
            score: score,
            similarity: combined,
            contourSimilarity: contourSimilarity,
            imageSimilarity: diff.similarity,
            thresholdScore: thresholdScore,
            verdict: verdict,
            diffRegions: diff.regions,
            holeComparison: holeComparison
        )
    }

    /// 孔特征比对（模板孔来自样张；检测孔实时识别，参数随模板）。
    /// contourFilter：检测画布归一化多边形——特征必须落在多边形内，
    /// 周边不属于零件的噪点一律剔除
    static func holeComparison(
        for detectionImage: UIImage,
        templateHoles: [HoleDetector.DetectedHole],
        minArea: Int = HoleDetector.defaultMinHoleArea,
        thresholdOffset: Float = 0,
        contourFilter: [CGPoint] = []
    ) -> HoleDetector.HoleComparison {
        guard !templateHoles.isEmpty,
              let cg = detectionImage.cgImage,
              let buffer = ImageUtils.pixelBuffer(from: cg, width: 640, height: 640),
              let grid = ImageDiffEngine.luminanceGrid(from: buffer, size: 128) else {
            return HoleDetector.HoleComparison(templateCount: templateHoles.count, detectionCount: 0, issues: [])
        }
        var detected = HoleDetector.detect(
            fromGray: grid, width: 128, height: 128,
            minArea: minArea, thresholdOffset: thresholdOffset
        )
        if contourFilter.count >= 3 {
            detected = detected.filter { pointInPolygon($0.center, polygon: contourFilter) }
        }
        return HoleDetector.compare(template: templateHoles, detection: detected)
    }

    /// 轮廓平滑（Chaikin 角切割，2 轮）——描边消除栅格锯齿更贴合零件
    static func smoothOutline(_ points: [CGPoint], iterations: Int = 2) -> [CGPoint] {
        guard points.count >= 4 else { return points }
        var current = points
        for _ in 0..<iterations {
            var smoothed: [CGPoint] = []
            let n = current.count
            for i in 0..<n {
                let p0 = current[i]
                let p1 = current[(i + 1) % n]
                smoothed.append(CGPoint(x: p0.x * 0.75 + p1.x * 0.25, y: p0.y * 0.75 + p1.y * 0.25))
                smoothed.append(CGPoint(x: p0.x * 0.25 + p1.x * 0.75, y: p0.y * 0.25 + p1.y * 0.75))
            }
            current = smoothed
        }
        // 均匀降采样到 ≤ 256 点
        let step = max(1, current.count / 256)
        return stride(from: 0, to: current.count, by: step).map { current[$0] }
    }

    /// 点是否在多边形内（射线法）——特征标注限定在零件轮廓内，
    /// 周边不属于零件的东西一律剔除（用户："周边不是该零件的东西要去掉"）
    static func pointInPolygon(_ point: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let pi = polygon[i], pj = polygon[j]
            let intersects = (pi.y > point.y) != (pj.y > point.y)
                && point.x < (pj.x - pi.x) * (point.y - pi.y) / (pj.y - pi.y) + pi.x
            if intersects { inside.toggle() }
            j = i
        }
        return inside
    }

    /// 学习匹配：轮廓对全部样张轮廓取最大 Hu 相似度（多样张学习——
    /// 同一零件多角度/光照的样张，任一匹配即认为找到零件）
    static func bestContourSimilarity(contour: [CGPoint], against sampleContours: [[CGPoint]]) -> Double {
        let detection = HuMoments(points: contour)
        return sampleContours.map { detection.similarity(to: HuMoments(points: $0)) }.max() ?? 0
    }

    /// 多张样张融合计算（用户要求"融合计算"，替代逐张取最佳）：
    /// 差异分/轮廓相似度/图像相似度按权重加权平均，权重 = 相似度²——
    /// 最像的样张主导；真实缺陷（缺件/多件）让所有样张分数都高，
    /// 融合后仍 NG；单张角度/光照不匹配被低权重稀释。
    /// 差异区域取"加权分数最高"的样张（最可疑位置）；
    /// 判定阈值取各样张阈值最大值（保守，不因某张阈值低而漏判）。
    static func fuse(
        results: [(outcome: ReferenceMatchOutcome, thresholdScore: Int)]
    ) -> (outcome: ReferenceMatchOutcome, worstIndex: Int) {
        guard !results.isEmpty else {
            return (ReferenceMatchOutcome(
                score: 0, similarity: 1.0, contourSimilarity: 1.0, imageSimilarity: 1.0,
                thresholdScore: 400, verdict: .ok, diffRegions: [],
                holeComparison: HoleDetector.HoleComparison(templateCount: 0, detectionCount: 0, issues: [])
            ), 0)
        }
        let sims = results.map { max($0.outcome.similarity, 0.05) }
        let weights = sims.map { $0 * $0 }
        let weightSum = weights.reduce(0, +)
        func weightedAverage(_ value: (ReferenceMatchOutcome) -> Double) -> Double {
            results.enumerated().reduce(0.0) { acc, pair in
                acc + value(pair.element.outcome) * weights[pair.offset]
            } / weightSum
        }
        let score = weightedAverage { $0.score }
        let contourSimilarity = weightedAverage { $0.contourSimilarity }
        let imageSimilarity = weightedAverage { $0.imageSimilarity }
        let thresholdScore = results.map { $0.thresholdScore }.max() ?? 400
        let verdict = verdict(score: score, thresholdScore: thresholdScore)
        // 最可疑样张：权重 × 分数最大
        let worstIndex = results.indices.max { a, b in
            weights[a] * results[a].outcome.score < weights[b] * results[b].outcome.score
        } ?? 0
        let worst = results[worstIndex].outcome
        return (ReferenceMatchOutcome(
            score: score,
            similarity: max(0, 1 - score / 1000),
            contourSimilarity: contourSimilarity,
            imageSimilarity: imageSimilarity,
            thresholdScore: thresholdScore,
            verdict: verdict,
            diffRegions: worst.diffRegions,
            holeComparison: HoleDetector.HoleComparison(templateCount: 0, detectionCount: 0, issues: [])
        ), worstIndex)
    }

    /// 差异分判定（明确规则：≥阈值 NG，≥0.6×阈值 复核，否则 OK）
    static func verdict(score: Double, thresholdScore: Int) -> ReferenceMatchVerdict {
        let threshold = Double(thresholdScore)
        if score >= threshold { return .ng }
        if score >= threshold * 0.6 { return .review }
        return .ok
    }

    // MARK: - 模板区域/孔特征编解码

    static func encodeRegions(_ regions: [CGRect]) -> String {
        let array = regions.map { [$0.minX, $0.minY, $0.width, $0.height] }
        let data = try! JSONSerialization.data(withJSONObject: array)
        return String(data: data, encoding: .utf8)!
    }

    static func decodeRegions(_ json: String) -> [CGRect] {
        guard let data = json.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[Double]] else {
            return []
        }
        return array.compactMap { values in
            guard values.count == 4 else { return nil }
            return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
        }
    }

    static func encodeHoles(_ holes: [HoleDetector.DetectedHole]) -> String {
        let array = holes.map { [$0.center.x, $0.center.y, $0.relativeArea, $0.radius, Double($0.kind.rawValue)] }
        let data = try! JSONSerialization.data(withJSONObject: array)
        return String(data: data, encoding: .utf8)!
    }

    static func decodeHoles(_ json: String) -> [HoleDetector.DetectedHole] {
        guard let data = json.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[Double]] else {
            return []
        }
        return array.compactMap { values in
            // 兼容旧格式（3 值：无半径/类型）
            if values.count >= 5 {
                return HoleDetector.DetectedHole(
                    center: CGPoint(x: values[0], y: values[1]),
                    relativeArea: values[2],
                    radius: values[3],
                    kind: HoleDetector.DetectedHole.Kind(rawValue: Int(values[4])) ?? .hole
                )
            }
            guard values.count == 3 else { return nil }
            return HoleDetector.DetectedHole(
                center: CGPoint(x: values[0], y: values[1]),
                relativeArea: values[2]
            )
        }
    }
}

/// 综合比对结果（结果页展示：双图对照 + 差异标注 + 分数明细）
struct ReferenceMatchOutcome {
    /// 差异分 0-1000（越大差异越大，≥阈值判 NG）
    var score: Double
    /// 综合相似度（1 - score/1000）
    var similarity: Double
    /// 轮廓 Hu 相似度
    var contourSimilarity: Double
    /// 图像差异相似度（按轮廓框对齐逐像素比对）
    var imageSimilarity: Double
    /// 判定阈值（零件级可调）
    var thresholdScore: Int
    var verdict: ReferenceMatchVerdict
    /// 显著差异区域（检测件图像归一化坐标，结果页画红框标注位置）
    var diffRegions: [CGRect]
    /// 孔特征比对报告（缺孔/多孔/堵孔/偏移）
    var holeComparison: HoleDetector.HoleComparison
}

/// 图像差异比对引擎（纯数组运算，可测）：
/// 双方图像按各自轮廓包围盒对齐 → 亮度归一化 → 逐像素差异 → 分块找显著差异区域。
/// 用于错漏装检测：局部缺件/多件在轮廓上几乎不可见，但像素差异显著。
enum ImageDiffEngine {
    static let canvasSize = 128
    static let blockSize = 16  // 8×8 网格
    static let strongBlockThreshold: Float = 0.35

    struct DiffResult {
        var similarity: Double
        var regions: [CGRect]
        /// 最强差异块分（0-1000）：最强块均值 /2 ×1000，上限 1000；无显著块为 0
        var peakScore: Double
        /// NCC 匹配信息（画布 128 网格坐标；nil = 非 NCC 路径）
        var nccMatch: (x: Int, y: Int)?
        var nccPatchOrigin: (x: Int, y: Int)?
    }

    /// 灰度亮度矩阵（BGRA 缓冲 → 128×128 亮度，y=0 在顶部）
    static func luminanceGrid(from pixelBuffer: CVPixelBuffer, size: Int = canvasSize) -> [Float]? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let srcWidth = CVPixelBufferGetWidth(pixelBuffer)
        let srcHeight = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let src = base.assumingMemoryBound(to: UInt8.self)
        var out = [Float](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size {
                let sx = min(x * srcWidth / size, srcWidth - 1)
                let sy = min(y * srcHeight / size, srcHeight - 1)
                let offset = sy * bytesPerRow + sx * 4
                let b = Float(src[offset]), g = Float(src[offset + 1]), r = Float(src[offset + 2])
                out[y * size + x] = 0.299 * r + 0.587 * g + 0.114 * b
            }
        }
        return out
    }

    /// 均值归零、标准差归一（抵消曝光差异）
    static func normalize(_ values: [Float]) -> [Float] {
        guard !values.isEmpty else { return values }
        let mean = values.reduce(0, +) / Float(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(values.count)
        let std = max(sqrt(variance), 1e-6)
        return values.map { ($0 - mean) / std }
    }

    /// 按包围盒裁剪并对齐到 size×size（双方轮廓框 → 同一画布 = 零件对齐）
    static func alignCrop(_ grid: [Float], bbox: CGRect, size: Int = canvasSize) -> [Float] {
        var out = [Float](repeating: 0, count: size * size)
        let bx = max(bbox.minX, 0), by = max(bbox.minY, 0)
        let bw = max(bbox.width, 0.05), bh = max(bbox.height, 0.05)
        for y in 0..<size {
            for x in 0..<size {
                let nx = CGFloat(x) / CGFloat(size - 1)
                let ny = CGFloat(y) / CGFloat(size - 1)
                let cx = (bx + nx * bw) * CGFloat(canvasSize)
                let cy = (by + ny * bh) * CGFloat(canvasSize)
                // 双线性采样
                let x0 = max(min(Int(cx), canvasSize - 1), 0)
                let y0 = max(min(Int(cy), canvasSize - 1), 0)
                let x1 = min(x0 + 1, canvasSize - 1)
                let y1 = min(y0 + 1, canvasSize - 1)
                let fx = cx - CGFloat(x0), fy = cy - CGFloat(y0)
                let v00 = grid[y0 * canvasSize + x0], v10 = grid[y0 * canvasSize + x1]
                let v01 = grid[y1 * canvasSize + x0], v11 = grid[y1 * canvasSize + x1]
                out[y * size + x] = Float(
                    CGFloat(v00) * (1 - fx) * (1 - fy) + CGFloat(v10) * fx * (1 - fy)
                    + CGFloat(v01) * (1 - fx) * fy + CGFloat(v11) * fx * fy
                )
            }
        }
        return out
    }

    /// 归一化点集 → 外扩包围盒（canvas 归一化坐标）
    static func bbox(of points: [CGPoint], margin: CGFloat = 0.12) -> CGRect? {
        guard !points.isEmpty else { return nil }
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return nil }
        let w = max(maxX - minX, 1e-3), h = max(maxY - minY, 1e-3)
        return CGRect(
            x: minX - w * margin, y: minY - h * margin,
            width: w * (1 + 2 * margin), height: h * (1 + 2 * margin)
        )
    }

    /// 实时追踪模板补丁：框选区域 → 区域并集包围盒补丁；
    /// 无区域 → 轮廓包围盒（外扩 10%）补丁。返回（补丁, 宽, 高）。
    /// 背景抗干扰：NCC 图样匹配不受背景杂物影响（用户要求）。
    static func liveTemplatePatch(
        sampleImage: UIImage,
        regions: [CGRect],
        contourPoints: [CGPoint]
    ) -> (patch: [Float], width: Int, height: Int)? {
        guard let cg = sampleImage.cgImage,
              let buffer = ImageUtils.pixelBuffer(from: cg, width: 640, height: 640),
              let grid = ImageDiffEngine.luminanceGrid(from: buffer, size: 128) else { return nil }

        let geometry = ImageUtils.letterbox(
            imageWidth: cg.width, imageHeight: cg.height, targetWidth: 640, targetHeight: 640
        )
        func toCanvas(_ p: CGPoint) -> (Double, Double) {
            ((Double(p.x) * Double(cg.width) * Double(geometry.scale) + Double(geometry.dx)) / 640.0,
             (Double(p.y) * Double(cg.height) * Double(geometry.scale) + Double(geometry.dy)) / 640.0)
        }

        var minX = 1.0, minY = 1.0, maxX = 0.0, maxY = 0.0
        if !regions.isEmpty {
            for region in regions {
                let p0 = toCanvas(CGPoint(x: region.minX, y: region.minY))
                let p1 = toCanvas(CGPoint(x: region.maxX, y: region.maxY))
                minX = min(minX, p0.0); minY = min(minY, p0.1)
                maxX = max(maxX, p1.0); maxY = max(maxY, p1.1)
            }
        } else if !contourPoints.isEmpty {
            let xs = contourPoints.map(\.x), ys = contourPoints.map(\.y)
            minX = Double(xs.min() ?? 0); minY = Double(ys.min() ?? 0)
            maxX = Double(xs.max() ?? 1); maxY = Double(ys.max() ?? 1)
            let padX = (maxX - minX) * 0.1, padY = (maxY - minY) * 0.1
            minX -= padX; minY -= padY; maxX += padX; maxY += padY
        } else {
            return nil
        }

        var gx0 = max(Int(minX * 128), 0), gy0 = max(Int(minY * 128), 0)
        var gx1 = min(Int(maxX * 128) + 1, 127), gy1 = min(Int(maxY * 128) + 1, 127)
        var tw = gx1 - gx0 + 1, th = gy1 - gy0 + 1
        guard tw >= 8, th >= 8 else { return nil }
        if tw > 64 { gx0 += (tw - 64) / 2; tw = 64 }
        if th > 64 { gy0 += (th - 64) / 2; th = 64 }
        var patch = [Float](repeating: 0, count: tw * th)
        for py in 0..<th {
            for px in 0..<tw {
                patch[py * tw + px] = grid[(gy0 + py) * 128 + gx0 + px]
            }
        }
        return (patch, tw, th)
    }

    /// NCC 模板区域匹配路径（框选区域存在时优先）：
    /// 模板区域图样在检测图中滑动搜索定位 → 对齐窗口差异 → 分数/差异区域。
    /// 不受背景杂物干扰（真实照片全局分割不稳定，见 tools/video-analysis/eval_pipeline.py）。
    static func nccCompare(
        detectionImage: UIImage, sampleImage: UIImage, regions: [CGRect]
    ) -> DiffResult? {
        guard !regions.isEmpty,
              let detCG = detectionImage.cgImage,
              let sampleCG = sampleImage.cgImage,
              let detBuffer = ImageUtils.pixelBuffer(from: detCG, width: 640, height: 640),
              let smpBuffer = ImageUtils.pixelBuffer(from: sampleCG, width: 640, height: 640),
              let detGrid = luminanceGrid(from: detBuffer),
              let smpGrid = luminanceGrid(from: smpBuffer) else { return nil }

        // 模板区域 → 样张画布坐标并集包围盒
        let sampleGeometry = ImageUtils.letterbox(
            imageWidth: sampleCG.width, imageHeight: sampleCG.height, targetWidth: 640, targetHeight: 640
        )
        var minX = 1.0, minY = 1.0, maxX = 0.0, maxY = 0.0
        for region in regions {
            let x0 = (Double(region.minX) * Double(sampleCG.width) * Double(sampleGeometry.scale) + Double(sampleGeometry.dx)) / 640.0
            let y0 = (Double(region.minY) * Double(sampleCG.height) * Double(sampleGeometry.scale) + Double(sampleGeometry.dy)) / 640.0
            let x1 = (Double(region.maxX) * Double(sampleCG.width) * Double(sampleGeometry.scale) + Double(sampleGeometry.dx)) / 640.0
            let y1 = (Double(region.maxY) * Double(sampleCG.height) * Double(sampleGeometry.scale) + Double(sampleGeometry.dy)) / 640.0
            minX = min(minX, x0); minY = min(minY, y0)
            maxX = max(maxX, x1); maxY = max(maxY, y1)
        }
        var gridX0 = max(Int(minX * 128), 0), gridY0 = max(Int(minY * 128), 0)
        var gridX1 = min(Int(maxX * 128) + 1, 127), gridY1 = min(Int(maxY * 128) + 1, 127)
        var tw = gridX1 - gridX0 + 1, th = gridY1 - gridY0 + 1
        guard tw >= 8, th >= 8 else { return nil }
        // 模板补丁限制 64×64（搜索速度）
        if tw > 64 { gridX0 += (tw - 64) / 2; tw = 64 }
        if th > 64 { gridY0 += (th - 64) / 2; th = 64 }
        var patch = [Float](repeating: 0, count: tw * th)
        for py in 0..<th {
            for px in 0..<tw {
                patch[py * tw + px] = smpGrid[(gridY0 + py) * 128 + gridX0 + px]
            }
        }

        // NCC 定位
        guard let match = TemplateMatcher.locate(
            template: patch, templateWidth: tw, templateHeight: th,
            in: detGrid, imageWidth: 128, imageHeight: 128
        ) else { return nil }
        let nccScore = match.score

        // 对齐窗口差异（亮度归一化后逐像素）→ 相似度与差异区域
        var winSum: Float = 0
        let count = tw * th
        for py in 0..<th {
            for px in 0..<tw {
                winSum += detGrid[(match.y + py) * 128 + match.x + px]
            }
        }
        let dMean = winSum / Float(count)
        let sMean = patch.reduce(0, +) / Float(count)
        var totalDiff: Float = 0
        var diffMap = [Float](repeating: 0, count: count)
        for py in 0..<th {
            for px in 0..<tw {
                let dv = detGrid[(match.y + py) * 128 + match.x + px] - dMean
                let sv = patch[py * tw + px] - sMean
                let d = abs(dv - sv)
                diffMap[py * tw + px] = d
                totalDiff += d
            }
        }
        let meanDiff = totalDiff / Float(count)
        let similarity = max(0, min(1, 1 - Double(meanDiff) / 2.0))
        let peakScore = max((1 - nccScore) * 1000, 0)

        // 差异区域（窗口内 16px 块；窗口过小直接整窗）
        let detGeometry = ImageUtils.letterbox(
            imageWidth: detCG.width, imageHeight: detCG.height, targetWidth: 640, targetHeight: 640
        )
        var regions_out: [CGRect] = []
        if tw >= 32, th >= 32 {
            let gx = tw / 16, gy = th / 16
            var blockMeans = [Float]()
            for by in 0..<gy {
                for bx in 0..<gx {
                    var sum: Float = 0
                    for py in 0..<16 {
                        for px in 0..<16 {
                            sum += diffMap[(by * 16 + py) * tw + bx * 16 + px]
                        }
                    }
                    blockMeans.append(sum / 256)
                }
            }
            let bMean = blockMeans.reduce(0, +) / Float(blockMeans.count)
            let bVar = blockMeans.reduce(0) { $0 + ($1 - bMean) * ($1 - bMean) } / Float(blockMeans.count)
            let threshold = max(strongBlockThreshold, bMean + 1.5 * sqrt(bVar))
            for (i, bm) in blockMeans.enumerated() where bm > threshold {
                let bx = i % gx, by = i / gx
                let canvasRect = CGRect(
                    x: Double(match.x + bx * 16) / 128.0, y: Double(match.y + by * 16) / 128.0,
                    width: 16.0 / 128.0, height: 16.0 / 128.0
                )
                regions_out.append(unmap(canvasRect, geometry: detGeometry, imageWidth: detCG.width, imageHeight: detCG.height))
            }
        }
        return DiffResult(
            similarity: similarity, regions: regions_out, peakScore: peakScore,
            nccMatch: (match.x, match.y), nccPatchOrigin: (gridX0, gridY0)
        )
    }

    /// 画布归一化矩形 → 原图归一化（与块标注同约定）
    static func unmap(_ rect: CGRect, geometry: LetterboxTransform, imageWidth: Int, imageHeight: Int) -> CGRect {
        let px = (rect.minX * geometry.canvasWidth - geometry.dx) / geometry.scale / CGFloat(imageWidth)
        let py = (rect.minY * geometry.canvasHeight - geometry.dy) / geometry.scale / CGFloat(imageHeight)
        let pw = rect.width * geometry.canvasWidth / geometry.scale / CGFloat(imageWidth)
        let ph = rect.height * geometry.canvasHeight / geometry.scale / CGFloat(imageHeight)
        return CGRect(x: max(min(px, 1), 0), y: max(min(py, 1), 0), width: max(min(pw, 1), 0), height: max(min(ph, 1), 0))
    }

    /// 主入口：比较检测件与样张（regions 非空时仅在这些模板区域内比对）
    static func compare(
        detectionImage: UIImage,
        sampleImage: UIImage,
        detectionPoints: [CGPoint],
        referencePoints: [CGPoint],
        regions: [CGRect] = []
    ) -> DiffResult {
        guard let detCG = detectionImage.cgImage,
              let sampleCG = sampleImage.cgImage,
              let detectionBuffer = ImageUtils.pixelBuffer(from: detCG, width: 640, height: 640),
              let sampleBuffer = ImageUtils.pixelBuffer(from: sampleCG, width: 640, height: 640),
              let detGrid = luminanceGrid(from: detectionBuffer),
              let refGrid = luminanceGrid(from: sampleBuffer),
              let detBBox = bbox(of: detectionPoints),
              let refBBox = bbox(of: referencePoints) else {
            return DiffResult(similarity: 0, regions: [], peakScore: 0, nccMatch: nil, nccPatchOrigin: nil)
        }

        let detCrop = normalize(alignCrop(detGrid, bbox: detBBox))
        let refCrop = normalize(alignCrop(refGrid, bbox: refBBox))

        // 模板区域掩码：非空时比对限定在框选区域（参考设备模板工作流）
        var weights: [Float]? = nil
        if !regions.isEmpty {
            let geometry = ImageUtils.letterbox(
                imageWidth: detCG.width, imageHeight: detCG.height, targetWidth: 640, targetHeight: 640
            )
            var mask = [Float](repeating: 0, count: canvasSize * canvasSize)
            for region in regions {
                // 原图归一化区域 → 640 画布归一化 → 掩码栅格
                let cx0 = (CGFloat(region.minX) * CGFloat(detCG.width) * geometry.scale + geometry.dx) / 640.0
                let cy0 = (CGFloat(region.minY) * CGFloat(detCG.height) * geometry.scale + geometry.dy) / 640.0
                let cx1 = (CGFloat(region.maxX) * CGFloat(detCG.width) * geometry.scale + geometry.dx) / 640.0
                let cy1 = (CGFloat(region.maxY) * CGFloat(detCG.height) * geometry.scale + geometry.dy) / 640.0
                for y in max(Int(cy0 * CGFloat(canvasSize)), 0)..<min(Int(cy1 * CGFloat(canvasSize)) + 1, canvasSize) {
                    for x in max(Int(cx0 * CGFloat(canvasSize)), 0)..<min(Int(cx1 * CGFloat(canvasSize)) + 1, canvasSize) {
                        mask[y * canvasSize + x] = 1
                    }
                }
            }
            weights = alignCrop(mask, bbox: detBBox)
        }

        var totalDiff: Float = 0
        var totalWeight: Float = 0
        let diffMap = (0..<detCrop.count).map { i -> Float in
            let d = abs(detCrop[i] - refCrop[i])
            let w = weights?[i] ?? 1
            totalDiff += d * w
            totalWeight += w
            return d
        }
        let meanDiff = totalWeight > 1e-6 ? totalDiff / totalWeight : 0
        // 归一化后 |a-b| 对无关内容期望 ≈ 1.4，用 /2 映射到 [0,1] 相似度
        let similarity = max(0, min(1, 1 - Double(meanDiff) / 2.0))

        // 分块找显著差异区域（标注位置；区域外块跳过）
        let gridCount = canvasSize / blockSize  // 8
        var blockMeans = [Float](repeating: -1, count: gridCount * gridCount)
        for by in 0..<gridCount {
            for bx in 0..<gridCount {
                var sum: Float = 0
                var wsum: Float = 0
                for py in 0..<blockSize {
                    for px in 0..<blockSize {
                        let x = bx * blockSize + px, y = by * blockSize + py
                        let w = weights?[y * canvasSize + x] ?? 1
                        sum += diffMap[y * canvasSize + x] * w
                        wsum += w
                    }
                }
                // 区域覆盖不足 1/4 的块不计
                blockMeans[by * gridCount + bx] = wsum > Float(blockSize * blockSize) * 0.25
                    ? sum / wsum
                    : -1
            }
        }
        let validBlocks = blockMeans.filter { $0 >= 0 }
        let blockMean = validBlocks.isEmpty ? 0 : validBlocks.reduce(0, +) / Float(validBlocks.count)
        let blockVar = validBlocks.isEmpty ? 0 : validBlocks.reduce(0) { $0 + ($1 - blockMean) * ($1 - blockMean) } / Float(validBlocks.count)
        let threshold = max(strongBlockThreshold, blockMean + 1.5 * sqrt(blockVar))

        var regions: [CGRect] = []
        for by in 0..<gridCount {
            for bx in 0..<gridCount where blockMeans[by * gridCount + bx] > threshold {
                // 块在 canvas 归一化坐标 → 检测件画布坐标 → 经 letterbox 反变换回原图坐标
                let blockRect = CGRect(
                    x: CGFloat(bx) / CGFloat(gridCount), y: CGFloat(by) / CGFloat(gridCount),
                    width: 1.0 / CGFloat(gridCount), height: 1.0 / CGFloat(gridCount)
                )
                regions.append(blockRect)
            }
        }
        // 最强差异块分：无显著块为 0；显著块按均值 /2 ×1000（上限 1000）
        let maxBlock = validBlocks.max() ?? 0
        let peakScore = maxBlock > threshold ? min(1000, Double(maxBlock / 2) * 1000) : 0

        // 最多标注 4 处（按差异强度排序已在块遍历内近似），并合并相邻块
        let merged = mergeAdjacent(regions)
        // 块坐标（640 画布归一化）→ 原图坐标（letterbox 反变换，与检测框同约定）
        let geometry = ImageUtils.letterbox(
            imageWidth: detCG.width, imageHeight: detCG.height, targetWidth: 640, targetHeight: 640
        )
        let unmap: (CGRect) -> CGRect = { r in
            let px = (r.minX * 640 - geometry.dx) / geometry.scale / CGFloat(detCG.width)
            let py = (r.minY * 640 - geometry.dy) / geometry.scale / CGFloat(detCG.height)
            let pw = r.width * 640 / geometry.scale / CGFloat(detCG.width)
            let ph = r.height * 640 / geometry.scale / CGFloat(detCG.height)
            return CGRect(
                x: max(min(px, 1), 0), y: max(min(py, 1), 0),
                width: max(min(pw, 1), 0), height: max(min(ph, 1), 0)
            )
        }
        return DiffResult(similarity: similarity, regions: merged.prefix(4).map(unmap), peakScore: peakScore, nccMatch: nil, nccPatchOrigin: nil)
    }

    /// 相邻块合并（8 邻域），避免同一差异拆成多个标注框
    static func mergeAdjacent(_ regions: [CGRect]) -> [CGRect] {
        let gridCount = CGFloat(canvasSize / blockSize)
        var cells = Set<Int>()
        for r in regions {
            let gx = Int(r.minX * gridCount), gy = Int(r.minY * gridCount)
            cells.insert(gy * Int(gridCount) + gx)
        }
        var result: [CGRect] = []
        var visited = Set<Int>()
        for cell in cells where !visited.contains(cell) {
            var stack = [cell]
            var minGX = Int(gridCount), maxGX = 0, minGY = Int(gridCount), maxGY = 0
            visited.insert(cell)
            while let c = stack.popLast() {
                let gx = c % Int(gridCount), gy = c / Int(gridCount)
                minGX = min(minGX, gx); maxGX = max(maxGX, gx)
                minGY = min(minGY, gy); maxGY = max(maxGY, gy)
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1)] {
                    let nx = gx + dx, ny = gy + dy
                    guard nx >= 0, nx < Int(gridCount), ny >= 0, ny < Int(gridCount) else { continue }
                    let n = ny * Int(gridCount) + nx
                    if cells.contains(n), !visited.contains(n) {
                        visited.insert(n)
                        stack.append(n)
                    }
                }
            }
            result.append(CGRect(
                x: CGFloat(minGX) / gridCount, y: CGFloat(minGY) / gridCount,
                width: CGFloat(maxGX - minGX + 1) / gridCount,
                height: CGFloat(maxGY - minGY + 1) / gridCount
            ))
        }
        return result.sorted { a, b in
            (a.width * a.height) > (b.width * b.height)
        }
    }
}

/// 轮廓选择策略（纯函数，可测）：
/// 从 Vision 返回的一堆轮廓（含背景噪点/阴影碎片）中选出"最像零件整体轮廓"的一条。
enum ContourSelector {
    /// - 过滤 1：轮廓点数量 ≥ 8（碎片噪点剔除；真机分割质量参差，24 点门槛过严）
    /// - 过滤 2：归一化包围盒面积 ∈ [0.01, 0.98]（太小=噪点，全屏=背景框）
    /// - 过滤 3：包围盒中心与画面中心距离 ≤ 0.45（手持拍摄宽松居中约束）
    /// - 命中多条时取包围盒面积最大者
    static func selectPartContour(from contours: [AIContour]) -> [CGPoint]? {
        var best: (area: Double, points: [CGPoint])?
        for contour in contours {
            let points = contour.normalizedPoints
            guard points.count >= 8 else { continue }
            let xs = points.map(\.x)
            let ys = points.map(\.y)
            guard let minX = xs.min(), let maxX = xs.max(),
                  let minY = ys.min(), let maxY = ys.max() else { continue }
            let width = maxX - minX
            let height = maxY - minY
            let area = Double(width * height)
            guard area >= 0.01, area <= 0.98 else { continue }
            let centerX = (minX + maxX) / 2
            let centerY = (minY + maxY) / 2
            let offset = hypot(centerX - 0.5, centerY - 0.5)
            guard offset <= 0.45 else { continue }
            if best == nil || area > best!.area {
                best = (area, points)
            }
        }
        return best?.points
    }
}

/// 标准样张（零件标准照 + 轮廓点 + 模板配置）。
/// 模板配置（参考设备同款工作流）：检测区域框选 + 比对差异分阈值。
@Model
final class ReferenceSampleEntity {
    @Attribute(.unique) var sampleID: String
    var partIDRaw: String
    var imageRelativePath: String
    /// 轮廓点 JSON（归一化坐标）
    var contourPointsJSON: String
    /// 检测区域 JSON（[[x,y,w,h]...] 归一化；空数组 = 全图比对）
    /// ⚠️ 属性必须有默认值——SwiftData 轻量迁移加字段依赖默认值，
    /// 否则旧版 App 升级后磁盘容器迁移失败 → 内存降级（真机"存储不可用"根因）
    var regionsJSON: String = "[]"
    /// 比对差异分阈值（0-1000，默认 400；分数 = (1-综合相似度)×1000，≥阈值判 NG）
    var thresholdScore: Int = 400
    /// 模板孔特征 JSON（[[x,y,relativeArea]...] 归一化；录样张时自动识别，可重新识别）
    var holesJSON: String = "[]"
    /// 最小孔面积（画布 128 像素数；每零件可调，降低孔误判）
    var minHoleArea: Int = HoleDetector.defaultMinHoleArea
    /// 分割阈值微调（-40~+40；负=更敏感；每零件可调，边缘识别不准时现场调）
    var thresholdOffset: Int = 0
    var createdAt: Date

    init(
        sampleID: String,
        partIDRaw: String,
        imageRelativePath: String,
        contourPointsJSON: String,
        regionsJSON: String = "[]",
        thresholdScore: Int = 400,
        holesJSON: String = "[]",
        minHoleArea: Int = HoleDetector.defaultMinHoleArea,
        thresholdOffset: Int = 0,
        createdAt: Date = Date()
    ) {
        self.sampleID = sampleID
        self.partIDRaw = partIDRaw
        self.imageRelativePath = imageRelativePath
        self.contourPointsJSON = contourPointsJSON
        self.regionsJSON = regionsJSON
        self.thresholdScore = thresholdScore
        self.holesJSON = holesJSON
        self.minHoleArea = minHoleArea
        self.thresholdOffset = thresholdOffset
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

    /// 删除样张图片文件（样张管理：删除实体时同步清理磁盘）
    func deleteImage(relativePath: String) {
        let url = url(forRelativePath: relativePath)
        try? fileManager.removeItem(at: url)
    }
}
