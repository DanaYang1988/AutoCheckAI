import Foundation

/// 阈值分割描边（纯数组运算，CI 可测）：
/// Otsu 二值化 → 与画布边缘连通的一类视为背景 → 另一类最大连通域 →
/// 边界点按质心角排序成轮廓（归一化、左上原点）。
/// 用于替代/兜底 Vision 轮廓：工业件与背景对比明显时，分割描边远比
/// Vision 的泛化轮廓准确（真机反馈"不能准确描边"）。
enum ObjectSegmenter {

    /// Otsu 全局阈值（类间方差最大）；供分割与孔检测共用
    static func otsuThreshold(_ grid: [Float]) -> Int {
        var hist = [Int](repeating: 0, count: 256)
        for v in grid {
            let idx = min(max(Int(v), 0), 255)
            hist[idx] += 1
        }
        let total = grid.count
        var sum = 0
        for (i, c) in hist.enumerated() { sum += i * c }
        var sumB = 0
        var wB = 0
        var maxVar = -1.0
        var threshold = 128
        for t in 0..<256 {
            wB += hist[t]
            if wB == 0 { continue }
            let wF = total - wB
            if wF == 0 { break }
            sumB += t * hist[t]
            let mB = Double(sumB) / Double(wB)
            let mF = Double(sum - sumB) / Double(wF)
            let between = Double(wB) * Double(wF) * (mB - mF) * (mB - mF)
            if between > maxVar {
                maxVar = between
                threshold = t
            }
        }
        return threshold
    }

    /// 二值化：暗类 = true（≤ 阈值）
    static func binarize(_ grid: [Float], threshold: Int) -> [Bool] {
        grid.map { $0 <= Float(threshold) }
    }

    /// 灰度图（y=0 顶部）→ 最大目标轮廓（归一化左上原点）；无有效目标返回 nil
    static func outline(fromGray grid: [Float], width: Int, height: Int) -> [CGPoint]? {
        guard width > 2, height > 2, grid.count == width * height else { return nil }
        let total = width * height

        // 1. 目标掩码 + 最大连通域（Otsu 二值化 → 触边类=背景 → 最大连通域）
        guard let (objectClass, component) = objectMask(fromGray: grid, width: width, height: height) else { return nil }

        // 5. 轮廓追踪：Moore 8 邻域顺时针绕边界一周（准确沿零件边缘走一圈）
        //    失败退回边界点质心角排序
        var ordered = traceBoundary(of: component, width: width, height: height)
        if ordered.count < 4 {
            ordered = orderByAngleAroundCentroid(
                boundaryCells(of: component, objectClass: objectClass, width: width, height: height),
                width: width, height: height
            )
        }
        guard ordered.count >= 4 else { return nil }

        // 6. 降采样（上限 256 点）+ 归一化
        let step = max(1, ordered.count / 256)
        let sampled = stride(from: 0, to: ordered.count, by: step).map { ordered[$0] }
        return sampled.map {
            CGPoint(
                x: Double($0.0) / Double(width - 1),
                y: Double($0.1) / Double(height - 1)
            )
        }
    }

    /// Moore 邻域追踪（8 连通顺时针边界）：从最上最左成员出发沿边界绕行一周。
    /// 返回有序边界单元格序列（追踪轮廓，适合描边与 Hu 矩）。
    static func traceBoundary(of component: Set<Int>, width: Int, height: Int) -> [(Int, Int)] {
        guard let start = component.min(by: {
            let (x0, y0) = ($0 % width, $0 / width)
            let (x1, y1) = ($1 % width, $1 / width)
            return y0 == y1 ? x0 < x1 : y0 < y1
        }) else { return [] }
        // 8 邻域方向（顺时针，y 向下屏幕坐标）
        let dirs = [(-1, 0), (-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1)]
        var boundary: [(Int, Int)] = []
        var current = start
        var backtrack = 0  // 来路方向索引（起点西侧必为非成员）
        let maxSteps = component.count * 8 + 8
        for _ in 0..<maxSteps {
            let cx = current % width, cy = current / width
            boundary.append((cx, cy))
            var moved = false
            // ⚠️ 从回溯方向"顺时针下一位"开始扫描（k=1...8）——跳过刚来的格子，
            // 否则会与上一格 ping-pong 死循环（CI 测试暴露：80×60 矩形只描出 6 点）
            for k in 1...8 {
                let dIndex = (backtrack + k) % 8
                let d = dirs[dIndex]
                let nx = cx + d.0, ny = cy + d.1
                guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                if component.contains(ny * width + nx) {
                    current = ny * width + nx
                    backtrack = (dIndex + 4) % 8  // 反向即新来路
                    moved = true
                    break
                }
            }
            if !moved { break }
            if current == start, boundary.count > 2 { break }
        }
        return boundary
    }

    /// 目标掩码 + 最大连通域（供描边与孔检测共用）。
    /// Otsu 二值化 → 与边缘连通的类视为背景 → 另一类最大连通域。
    static func objectMask(fromGray grid: [Float], width: Int, height: Int) -> (mask: [Bool], component: Set<Int>)? {
        guard width > 2, height > 2, grid.count == width * height else { return nil }
        let threshold = otsuThreshold(grid)
        let dark = binarize(grid, threshold: threshold)
        let darkTouchesBorder = touchesBorder(dark, width: width, height: height)
        let objectClass = darkTouchesBorder ? dark.map { !$0 } : dark
        guard let component = largestComponent(objectClass, width: width, height: height),
              !component.isEmpty else { return nil }
        return (objectClass, component)
    }

    /// 该类是否接触画布边缘（BFS）
    static func touchesBorder(_ mask: [Bool], width: Int, height: Int) -> Bool {
        var visited = [Bool](repeating: false, count: mask.count)
        var queue: [Int] = []
        for x in 0..<width {
            for y in [0, height - 1] {
                let idx = y * width + x
                if mask[idx] { queue.append(idx) }
            }
        }
        for y in 1..<(height - 1) {
            for x in [0, width - 1] {
                let idx = y * width + x
                if mask[idx] { queue.append(idx) }
            }
        }
        while let idx = queue.popLast() {
            if visited[idx] { continue }
            visited[idx] = true
            let x = idx % width, y = idx / width
            for (dx, dy) in [(0, 1), (0, -1), (1, 0), (-1, 0)] {
                let nx = x + dx, ny = y + dy
                guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                let n = ny * width + nx
                if mask[n], !visited[n] { queue.append(n) }
            }
        }
        return visited.contains(true)
    }

    /// 最大连通域（返回成员下标集合；空返回 nil）
    static func largestComponent(_ mask: [Bool], width: Int, height: Int) -> Set<Int>? {
        var visited = [Bool](repeating: false, count: mask.count)
        var best: Set<Int> = []
        for start in 0..<mask.count where mask[start] && !visited[start] {
            var component: Set<Int> = []
            var queue = [start]
            visited[start] = true
            while let idx = queue.popLast() {
                component.insert(idx)
                let x = idx % width, y = idx / width
                for (dx, dy) in [(0, 1), (0, -1), (1, 0), (-1, 0)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                    let n = ny * width + nx
                    if mask[n], !visited[n] {
                        visited[n] = true
                        queue.append(n)
                    }
                }
            }
            if component.count > best.count { best = component }
        }
        return best.isEmpty ? nil : best
    }

    /// 边界成员（4 邻域存在非成员）
    static func boundaryCells(of component: Set<Int>, objectClass: [Bool], width: Int, height: Int) -> [(Int, Int)] {
        var cells: [(Int, Int)] = []
        for idx in component {
            let x = idx % width, y = idx / width
            var isBoundary = false
            for (dx, dy) in [(0, 1), (0, -1), (1, 0), (-1, 0)] {
                let nx = x + dx, ny = y + dy
                guard nx >= 0, nx < width, ny >= 0, ny < height else {
                    isBoundary = true
                    continue
                }
                if !objectClass[ny * width + nx] { isBoundary = true }
            }
            if isBoundary { cells.append((x, y)) }
        }
        return cells
    }

    /// 按质心角排序（描边顺序；凹形零件近似可接受）
    static func orderByAngleAroundCentroid(_ cells: [(Int, Int)], width: Int, height: Int) -> [(Int, Int)] {
        guard !cells.isEmpty else { return cells }
        let cx = Double(cells.reduce(0) { $0 + $1.0 }) / Double(cells.count)
        let cy = Double(cells.reduce(0) { $0 + $1.1 }) / Double(cells.count)
        return cells.sorted {
            let a1 = atan2(Double($0.1) - cy, Double($0.0) - cx)
            let a2 = atan2(Double($1.1) - cy, Double($1.0) - cx)
            return a1 < a2
        }
    }
}
