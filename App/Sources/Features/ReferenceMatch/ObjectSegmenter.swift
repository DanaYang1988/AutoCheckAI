import Foundation

/// 阈值分割描边（纯数组运算，CI 可测）：
/// Otsu 二值化 → 与画布边缘连通的一类视为背景 → 另一类最大连通域 →
/// 边界点按质心角排序成轮廓（归一化、左上原点）。
/// 用于替代/兜底 Vision 轮廓：工业件与背景对比明显时，分割描边远比
/// Vision 的泛化轮廓准确（真机反馈"不能准确描边"）。
enum ObjectSegmenter {

    /// 灰度图（y=0 顶部）→ 最大目标轮廓（归一化左上原点）；无有效目标返回 nil
    static func outline(fromGray grid: [Float], width: Int, height: Int) -> [CGPoint]? {
        guard width > 2, height > 2, grid.count == width * height else { return nil }
        let total = width * height

        // 1. Otsu 阈值
        var hist = [Int](repeating: 0, count: 256)
        for v in grid {
            let idx = min(max(Int(v), 0), 255)
            hist[idx] += 1
        }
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

        // 2. 二值化（暗类 = true）
        var dark = [Bool](repeating: false, count: total)
        for (i, v) in grid.enumerated() { dark[i] = v < Float(threshold) }

        // 3. 与边缘连通的类视为背景（零件在画面内，背景触边）
        let darkTouchesBorder = touchesBorder(dark, width: width, height: height)
        let objectClass = darkTouchesBorder ? dark.map { !$0 } : dark

        // 4. 最大连通域
        guard let component = largestComponent(objectClass, width: width, height: height),
              !component.isEmpty else { return nil }

        // 5. 边界点（4 邻域接触背景的成员）+ 质心角排序
        let boundary = boundaryCells(of: component, objectClass: objectClass, width: width, height: height)
        guard boundary.count >= 4 else { return nil }
        let ordered = orderByAngleAroundCentroid(boundary, width: width, height: height)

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
