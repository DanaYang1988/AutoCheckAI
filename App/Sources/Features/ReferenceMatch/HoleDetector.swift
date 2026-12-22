import Foundation

/// 孔/特征主动识别（协议第 2 条：开孔未开/多开孔/堵塞 + 焊接螺柱等特征）。
/// 两类特征：
/// - 孔类（方孔/椭圆孔/不规则孔）：零件区域内被"包围"的背景连通域
///   （与画布边缘不连通、包围盒落在零件内留边距）——形状不限，圆度不滤
/// - 螺柱/凸台类：零件像素中灰度显著偏离零件均值的连通域（凸起顶面
///   反光或底部阴影）——同样被零件包围
/// 纯数组运算，CI 可测。
enum HoleDetector {

    struct DetectedHole: Equatable {
        enum Kind: Int { case hole = 0, stud = 1 }

        /// 中心（画布归一化，左上原点）
        var center: CGPoint
        /// 相对面积 = 特征面积 / 零件面积（堵塞判定：检测孔面积 < 模板 50%）
        var relativeArea: Double
        /// 画布归一化半径（显示标注比例贴合实际特征大小）
        var radius: Double
        /// 特征类型（孔/螺柱；比对按位置，类型用于显示着色）
        var kind: Kind

        init(center: CGPoint, relativeArea: Double, radius: Double = 0.01, kind: Kind = .hole) {
            self.center = center
            self.relativeArea = relativeArea
            self.radius = radius
            self.kind = kind
        }
    }

    /// 孔分量最小面积（画布 128×128 下的像素数，默认 4；每零件可调——
    /// 用户要求"不管多小的特征都单独标注"，4 为噪点底线，可下调到 2）
    static let defaultMinHoleArea = 4
    /// 螺柱对比阈值：|像素 − 零件均值| 超过该值视为凸台特征（顶面反光/底部阴影）
    static let studContrast: Float = 60
    /// 特征对比度下限：|特征均值 − 零件均值| ≥ 40 才算特征——
    /// 真实孔/螺柱与零件表面差异大，纹理噪点对比弱（真机"222 旁边噪点太多"）
    static let minFeatureContrast: Float = 40

    /// 从灰度图检测零件上的特征（孔类+螺柱类，按 x 排序稳定输出）。
    /// minArea：最小特征面积（可调）；thresholdOffset：分割阈值微调（传给分割）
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
        let margin = max(1, (maxPX - minPX) / 40)

        var features: [DetectedHole] = []

        // 背景基准灰阶（外圈 2 像素平均）：被包围分量与背景接近 = 通孔（露出背景），
        // 差异大 = 表面特征（螺柱/凸台顶面等异色区域）
        var bgSum = 0.0
        var bgCount = 0
        for idx in 0..<grid.count {
            let x = idx % width, y = idx / width
            if x < 2 || x >= width - 2 || y < 2 || y >= height - 2 {
                bgSum += Double(grid[idx])
                bgCount += 1
            }
        }
        let bgMean = Float(bgSum / Double(max(bgCount, 1)))

        // 零件均值（特征对比度过滤基准）
        var partSum = 0.0
        for idx in part { partSum += Double(grid[idx]) }
        let partMean = Float(partSum / Double(partArea))

        // 1) 孔/表面特征：被包围的背景连通域（形状不限——方孔/椭圆孔/不规则孔均可）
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
            // 对比度过滤：与零件表面颜色差异 ≥ 40 灰阶（纹理噪点对比弱被滤除）
            let holeMean = Float(cells.reduce(0.0) { $0 + Double(grid[$1.y * width + $1.x]) } / Double(cells.count))
            guard abs(holeMean - partMean) >= minFeatureContrast else { continue }
            // 长条分量拆分（两个螺柱被桥接成一个分量——真机"两个螺柱标注在一起"）：
            // 包围盒长宽比 > 2.5 且面积 ≥ 2×最小面积 → 沿长轴对半切成两个特征
            let width_ = maxX - minX + 1
            let height_ = maxY - minY + 1
            let cellMean = Float(cells.reduce(0.0) { $0 + Double(grid[$1.y * width + $1.x]) } / Double(cells.count))
            let kind: DetectedHole.Kind = abs(cellMean - bgMean) < 50 ? .hole : .stud
            let aspect = Double(max(width_, height_)) / Double(max(min(width_, height_), 1))
            // 仅螺柱类拆分（长条形孔/不规则孔是合法特征，不能误切）
            if kind == .stud, aspect > 2.5, cells.count >= minArea * 2 {
                let halfA = cells.filter { width_ >= height_ ? $0.x < minX + width_ / 2 : $0.y < minY + height_ / 2 }
                let halfB = cells.filter { width_ >= height_ ? $0.x >= minX + width_ / 2 : $0.y >= minY + height_ / 2 }
                for half in [halfA, halfB] where half.count >= minArea {
                    let hx = Double(half.reduce(0) { $0 + $1.x }) / Double(half.count)
                    let hy = Double(half.reduce(0) { $0 + $1.y }) / Double(half.count)
                    features.append(DetectedHole(
                        center: CGPoint(x: hx / Double(width - 1), y: hy / Double(height - 1)),
                        relativeArea: Double(half.count) / Double(partArea),
                        radius: sqrt(Double(half.count) / Double.pi) / Double(width - 1),
                        kind: kind
                    ))
                }
                continue
            }
            let cx = Double(cells.reduce(0) { $0 + $1.x }) / Double(cells.count)
            let cy = Double(cells.reduce(0) { $0 + $1.y }) / Double(cells.count)
            features.append(DetectedHole(
                center: CGPoint(x: cx / Double(width - 1), y: cy / Double(height - 1)),
                relativeArea: Double(cells.count) / Double(partArea),
                radius: sqrt(Double(cells.count) / Double.pi) / Double(width - 1),
                kind: kind
            ))
        }

        // 2) 螺柱/凸台类：零件像素中灰度显著偏离零件均值的连通域（partMean 已在上方计算）
        var deviation = [Bool](repeating: false, count: grid.count)
        for idx in part {
            if abs(grid[idx] - partMean) > studContrast {
                deviation[idx] = true
            }
        }
        var devVisited = [Bool](repeating: false, count: grid.count)
        for start in 0..<grid.count where deviation[start] && !devVisited[start] {
            var cells: [(x: Int, y: Int)] = []
            var queue = [start]
            devVisited[start] = true
            var minX = width, maxX = 0, minY = height, maxY = 0
            while let idx = queue.popLast() {
                let x = idx % width, y = idx / width
                cells.append((x, y))
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                for (dx, dy) in [(0, 1), (0, -1), (1, 0), (-1, 0)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                    let n = ny * width + nx
                    if deviation[n], !devVisited[n] {
                        devVisited[n] = true
                        queue.append(n)
                    }
                }
            }
            guard cells.count >= minArea,
                  cells.count < partArea / 2,
                  minX > minPX + margin, maxX < maxPX - margin,
                  minY > minPY + margin, maxY < maxPY - margin else { continue }
            let cx = Double(cells.reduce(0) { $0 + $1.x }) / Double(cells.count)
            let cy = Double(cells.reduce(0) { $0 + $1.y }) / Double(cells.count)
            features.append(DetectedHole(
                center: CGPoint(x: cx / Double(width - 1), y: cy / Double(height - 1)),
                relativeArea: Double(cells.count) / Double(partArea),
                radius: sqrt(Double(cells.count) / Double.pi) / Double(width - 1),
                kind: .stud
            ))
        }

        return features.sorted { $0.center.x < $1.center.x }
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
