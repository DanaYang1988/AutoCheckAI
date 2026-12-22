import Foundation

/// 孔特征主动识别（协议第 2 条：开孔未开/多开孔/堵塞）。
/// 原理：零件区域内部被"包围"的背景连通域 = 孔——
/// 与画布边缘不连通的非零件类分量、且其包围盒落在零件包围盒内部（留边距）。
/// 纯数组运算，CI 可测。
enum HoleDetector {

    struct DetectedHole: Equatable {
        /// 中心（画布归一化，左上原点）
        var center: CGPoint
        /// 相对面积 = 孔面积 / 零件面积（堵塞判定：检测孔面积 < 模板 50%）
        var relativeArea: Double
    }

    /// 孔分量最小面积（画布 128×128 下的像素数，默认 12；每零件可调——滤噪点）
    static let defaultMinHoleArea = 12
    /// 圆度下限（4πA/P²）：真实孔接近圆形；纹理/阴影/划痕形状不规则被滤除
    static let minCircularity = 0.35

    /// 从灰度图检测零件上的孔（中心/相对面积，按 x 排序稳定输出）。
    /// minArea：最小孔面积（可调）；thresholdOffset：分割阈值微调（传给分割）
    static func detect(
        fromGray grid: [Float],
        width: Int,
        height: Int,
        minArea: Int = defaultMinHoleArea,
        thresholdOffset: Float = 0
    ) -> [DetectedHole] {
        guard let (objectClass, part) = ObjectSegmenter.objectMask(
            fromGray: grid, width: width, height: height, thresholdOffset: thresholdOffset
        ) else {
            return []
        }
        let background = objectClass.map { !$0 }
        let partArea = part.count

        // 零件包围盒
        var minPX = width, maxPX = 0, minPY = height, maxPY = 0
        for idx in part {
            minPX = min(minPX, idx % width); maxPX = max(maxPX, idx % width)
            minPY = min(minPY, idx / width); maxPY = max(maxPY, idx / width)
        }
        let margin = max(2, (maxPX - minPX) / 20)

        // 背景分量 → 孔候选（不触画布边、包围盒完全落在零件包围盒内）
        var holes: [DetectedHole] = []
        var visited = [Bool](repeating: false, count: background.count)
        for start in 0..<background.count where background[start] && !visited[start] {
            var cells: [(x: Int, y: Int)] = []
            var queue = [start]
            visited[start] = true
            var touchesBorder = false
            var minX = width, maxX = 0, minY = height, maxY = 0
            while let idx = queue.popLast() {
                let x = idx % width, y = idx / width
                cells.append((x, y))
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                if x == 0 || x == width - 1 || y == 0 || y == height - 1 { touchesBorder = true }
                for (dx, dy) in [(0, 1), (0, -1), (1, 0), (-1, 0)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                    let n = ny * width + nx
                    if background[n], !visited[n] {
                        visited[n] = true
                        queue.append(n)
                    }
                }
            }
            guard !touchesBorder,
                  cells.count >= minArea,
                  cells.count < partArea / 2,  // 过大 = 不是孔（如零件断裂）
                  minX > minPX + margin, maxX < maxPX - margin,
                  minY > minPY + margin, maxY < maxPY - margin else { continue }
            // 圆度过滤：真实孔接近圆形；纹理/阴影/划痕/凹槽形状不规则
            let perimeter = boundaryPerimeter(cells)
            guard perimeter > 0 else { continue }
            let circularity = 4 * Double.pi * Double(cells.count) / (Double(perimeter) * Double(perimeter))
            guard circularity >= minCircularity else { continue }
            let cx = Double(cells.reduce(0) { $0 + $1.x }) / Double(cells.count)
            let cy = Double(cells.reduce(0) { $0 + $1.y }) / Double(cells.count)
            holes.append(DetectedHole(
                center: CGPoint(x: cx / Double(width - 1), y: cy / Double(height - 1)),
                relativeArea: Double(cells.count) / Double(partArea)
            ))
        }
        return holes.sorted { $0.center.x < $1.center.x }
    }

    /// 边界周长（4 邻域：成员数×4 − 相邻对数×2，用于圆度）
    static func boundaryPerimeter(_ cells: [(x: Int, y: Int)]) -> Int {
        let set = Set(cells.map { $0.y << 16 | $0.x })
        var adjacentPairs = 0
        for cell in cells {
            for (dx, dy) in [(0, 1), (1, 0)] {
                let nx = cell.x + dx, ny = cell.y + dy
                if set.contains(ny << 16 | nx) { adjacentPairs += 1 }
            }
        }
        return cells.count * 4 - adjacentPairs * 2
    }

    // MARK: - 孔比对（模板 vs 检测）

    enum HoleIssue: Equatable {
        case missing(hole: DetectedHole)          // 模板有、检测无（未开孔/堵死）
        case extra(hole: DetectedHole)            // 检测有、模板无（多开孔）
        case blocked(template: DetectedHole, detection: DetectedHole)  // 堵孔一半以上
        case offset(template: DetectedHole, detection: DetectedHole, distance: Double)  // 位置偏移
    }

    struct HoleComparison {
        var templateCount: Int
        var detectionCount: Int
        var issues: [HoleIssue]
        var hasIssues: Bool { !issues.isEmpty }
    }

    /// 匹配容差（归一化中心距）
    static let matchTolerance = 0.12
    /// 堵塞判定：检测孔面积 < 模板 50%（协议：堵孔一半以上）
    static let blockedAreaRatio = 0.5
    /// 偏移超限（归一化距离）
    static let offsetTolerance = 0.06

    static func compare(template: [DetectedHole], detection: [DetectedHole]) -> HoleComparison {
        var issues: [HoleIssue] = []
        var usedDetection = [Bool](repeating: false, count: detection.count)

        for t in template {
            var bestIndex: Int?
            var bestDistance = Double.greatestFiniteMagnitude
            for (i, d) in detection.enumerated() where !usedDetection[i] {
                let dist = hypot(d.center.x - t.center.x, d.center.y - t.center.y)
                if dist < bestDistance {
                    bestDistance = dist
                    bestIndex = i
                }
            }
            if let i = bestIndex, bestDistance <= matchTolerance {
                usedDetection[i] = true
                let d = detection[i]
                if d.relativeArea < t.relativeArea * blockedAreaRatio {
                    issues.append(.blocked(template: t, detection: d))
                } else if bestDistance > offsetTolerance {
                    issues.append(.offset(template: t, detection: d, distance: bestDistance))
                }
            } else {
                issues.append(.missing(hole: t))
            }
        }
        for (i, d) in detection.enumerated() where !usedDetection[i] {
            issues.append(.extra(hole: d))
        }
        return HoleComparison(
            templateCount: template.count,
            detectionCount: detection.count,
            issues: issues
        )
    }
}
