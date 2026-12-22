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
    static func outline(fromGray grid: [Float], width: Int, height: Int, thresholdOffset: Float = 0) -> [CGPoint]? {
        guard width > 2, height > 2, grid.count == width * height else { return nil }
        let total = width * height

        // 1. 目标掩码 + 最大连通域（自适应阈值 → 触边类=背景 → 最大连通域）
        guard let (objectClass, component) = objectMask(fromGray: grid, width: width, height: height, thresholdOffset: thresholdOffset) else { return nil }

        // 5. 轮廓提取：行进方块（marching squares）——在 0.5 格边界处精确贴合
        //    零件真实外缘（格心追踪天然内缩半格+阈值侵蚀，真机"轮廓收窄"）
        //    失败退回 Moore 追踪/质心角排序
        var contourPoints: [(Double, Double)] = marchingSquaresContour(
            mask: objectClass, width: width, height: height, targetCells: component
        )
        if contourPoints.count < 4 {
            var ordered = traceBoundary(of: component, width: width, height: height)
            if ordered.count < 4 {
                ordered = orderByAngleAroundCentroid(
                    boundaryCells(of: component, objectClass: objectClass, width: width, height: height),
                    width: width, height: height
                )
            }
            contourPoints = ordered.map { (Double($0.0), Double($0.1)) }
        }
        guard contourPoints.count >= 4 else { return nil }

        // 6. 降采样（上限 512 点，描边更贴合）+ 归一化
        let step = max(1, contourPoints.count / 512)
        let sampled = stride(from: 0, to: contourPoints.count, by: step).map { contourPoints[$0] }
        return sampled.map {
            CGPoint(
                x: Double($0.0) / Double(width - 1),
                y: Double($0.1) / Double(height - 1)
            )
        }
    }

    /// 行进方块轮廓：对目标掩码在格角坐标系提取 0.5 格边界，精确贴合零件外缘。
    /// 输出闭合环（取最长环 = 外轮廓），格角坐标（0..width, 0..height）。
    static func marchingSquaresContour(mask: [Bool], width: Int, height: Int, targetCells: Set<Int>) -> [(Double, Double)] {
        guard width > 1, height > 1, mask.count == width * height else { return [] }
        // 快速路径：掩码 = 目标分量本身（目标类可能有多个分量时取目标分量）
        var grid = [Bool](repeating: false, count: mask.count)
        for idx in targetCells { grid[idx] = true }

        func value(_ x: Int, _ y: Int) -> Bool {
            guard x >= 0, x < width, y >= 0, y < height else { return false }
            return grid[y * width + x]
        }

        struct Segment: Hashable {
            var x1: Double, y1: Double, x2: Double, y2: Double
        }

        var segments: [Segment] = []
        for y in 0..<(height - 1) {
            for x in 0..<(width - 1) {
                let tl = value(x, y), tr = value(x + 1, y)
                let br = value(x + 1, y + 1), bl = value(x, y + 1)
                let index = (tl ? 1 : 0) | (tr ? 2 : 0) | (br ? 4 : 0) | (bl ? 8 : 0)
                guard index != 0, index != 15 else { continue }
                let cx = Double(x), cy = Double(y)
                // 各边中点
                let top = (cx + 0.5, cy), right = (cx + 1, cy + 0.5)
                let bottom = (cx + 0.5, cy + 1), left = (cx, cy + 0.5)
                let center = (cx + 0.5, cy + 0.5)
                func add(_ a: (Double, Double), _ b: (Double, Double)) {
                    segments.append(Segment(x1: a.0, y1: a.1, x2: b.0, y2: b.1))
                }
                switch index {
                case 1, 14: add(left, top)
                case 2, 13: add(top, right)
                case 3, 12: add(left, right)
                case 4, 11: add(bottom, right)
                case 5: add(left, top); add(bottom, right)          // 对角（tl+br）鞍点
                case 6, 9: add(top, bottom)                          // 右半/左半竖边
                case 7, 8: add(left, bottom)
                case 10: add(left, bottom); add(top, right)          // 对角（tr+bl）鞍点
                default: break
                }
            }
        }
        guard !segments.isEmpty else { return [] }

        // 链成闭合环，取最长环（外轮廓）
        var adjacency: [String: [Int]] = [:]
        for (i, s) in segments.enumerated() {
            let key1 = "\(Int(s.x1 * 2)):\(Int(s.y1 * 2))"
            let key2 = "\(Int(s.x2 * 2)):\(Int(s.y2 * 2))"
            adjacency[key1, default: []].append(i)
            adjacency[key2, default: []].append(i)
        }
        var used = [Bool](repeating: false, count: segments.count)
        var loops: [[(Double, Double)]] = []
        for startIndex in segments.indices where !used[startIndex] {
            used[startIndex] = true
            var loop = [(segments[startIndex].x1, segments[startIndex].y1)]
            var cursor = (segments[startIndex].x2, segments[startIndex].y2)
            var guardCount = 0
            while guardCount <= segments.count + 1 {
                guardCount += 1
                let key = "\(Int(cursor.0 * 2)):\(Int(cursor.1 * 2))"
                var nextIndex: Int?
                for candidate in adjacency[key] ?? [] where !used[candidate] {
                    nextIndex = candidate
                    break
                }
                if let next = nextIndex {
                    used[next] = true
                    let seg = segments[next]
                    if abs(seg.x1 - cursor.0) < 1e-9, abs(seg.y1 - cursor.1) < 1e-9 {
                        cursor = (seg.x2, seg.y2)
                    } else if abs(seg.x2 - cursor.0) < 1e-9, abs(seg.y2 - cursor.1) < 1e-9 {
                        cursor = (seg.x1, seg.y1)
                    } else {
                        break  // 链条断裂（孤立段）
                    }
                    loop.append(cursor)
                } else {
                    break
                }
            }
            if loop.count >= 4 { loops.append(loop) }
        }
        guard let longest = loops.max(by: { $0.count < $1.count }) else { return [] }
        return longest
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

    /// 自适应阈值二值化（局部均值 + 偏移）：光照不均时边缘远比 Otsu 全局阈值准确。
    /// 积分图加速：window 为局部窗口半径（像素），offset 为阈值偏移
    /// （负值更敏感——阈值微调滑块语义）。
    static func adaptiveMask(fromGray grid: [Float], width: Int, height: Int, offset: Float = 0, window: Int = 15) -> [Bool] {
        guard width > 2, height > 2, grid.count == width * height else { return [] }
        // 积分图
        var integral = [Double](repeating: 0, count: (width + 1) * (height + 1))
        for y in 0..<height {
            var rowSum = 0.0
            for x in 0..<width {
                rowSum += Double(grid[y * width + x])
                integral[(y + 1) * (width + 1) + x + 1] = integral[y * (width + 1) + x + 1] + rowSum
            }
        }
        // 均匀区域（|像素 − 局部均值| < 3，无局部对比）自适应阈值失效——
        // 回退全局 Otsu 分类，否则零件内部大片均匀区域会被误判为背景
        // （CI 合成图测试暴露：孔检测多出虚假分量）
        let globalThreshold = Float(otsuThreshold(grid))
        var mask = [Bool](repeating: false, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let x0 = max(0, x - window), x1 = min(width - 1, x + window)
                let y0 = max(0, y - window), y1 = min(height - 1, y + window)
                let area = (x1 - x0 + 1) * (y1 - y0 + 1)
                let sum = integral[(y1 + 1) * (width + 1) + x1 + 1]
                    - integral[y0 * (width + 1) + x1 + 1]
                    - integral[(y1 + 1) * (width + 1) + x0]
                    + integral[y0 * (width + 1) + x0]
                let localMean = Float(sum / Double(area))
                let value = grid[y * width + x]
                if abs(value - localMean) < 3 {
                    mask[y * width + x] = value <= globalThreshold
                } else {
                    mask[y * width + x] = value < localMean + offset
                }
            }
        }
        return mask
    }

    /// 背景颜色模型（边框环鲁棒统计）：中位数 + MAD 容差。
    /// 与背景颜色接近的像素 = 背景；letterbox 灰条（114±8）强制背景。
    /// 对抗背景纹理/阴影干扰（用户："清晰区分零件边缘与背景，不要被干扰"）。
    static func backgroundModelMask(fromGray grid: [Float], width: Int, height: Int) -> [Bool] {
        var ring: [Float] = []
        for y in 0..<height {
            for x in 0..<width where x < 2 || x >= width - 2 || y < 2 || y >= height - 2 {
                let v = grid[y * width + x]
                if abs(v - 114) >= 8 {  // 灰条不参与背景统计
                    ring.append(v)
                }
            }
        }
        guard ring.count > 8 else { return [] }
        let sorted = ring.sorted()
        let median = sorted[sorted.count / 2]
        let deviations = ring.map { abs($0 - median) }.sorted()
        let mad = deviations[deviations.count / 2]
        let tolerance = max(3 * 1.4826 * mad, 12)
        return grid.map { abs($0 - median) < tolerance || abs($0 - 114) < 8 }
    }

    /// 目标掩码 + 最大连通域（供描边与孔检测共用）。
    /// 首选背景颜色模型（抗干扰最强）→ 自适应阈值 → Otsu；
    /// 目标分量面积异常（<1% 或 >90% 画布）换下一路径。
    /// thresholdOffset：阈值微调（负=更敏感，用户可调，每零件独立）。
    static func objectMask(fromGray grid: [Float], width: Int, height: Int, thresholdOffset: Float = 0) -> (mask: [Bool], component: Set<Int>)? {
        guard width > 2, height > 2, grid.count == width * height else { return nil }

        func validate(_ mask: [Bool]) -> (mask: [Bool], component: Set<Int>)? {
            guard let component = largestComponent(mask, width: width, height: height),
                  !component.isEmpty else { return nil }
            let ratio = Double(component.count) / Double(width * height)
            guard ratio > 0.01, ratio < 0.9 else { return nil }
            return (mask, component)
        }

        // 1) 背景颜色模型：非背景分量 = 目标候选
        let bgModel = backgroundModelMask(fromGray: grid, width: width, height: height)
        if !bgModel.isEmpty {
            let candidate = bgModel.map { !$0 }
            if let result = validate(candidate) {
                return result
            }
        }

        func resolve(_ dark: [Bool]) -> (mask: [Bool], component: Set<Int>)? {
            let darkTouchesBorder = touchesBorder(dark, width: width, height: height)
            let light = dark.map { !$0 }
            let lightTouchesBorder = touchesBorder(light, width: width, height: height)

            // 目标类判定（真机"边缘范围太小，没有包含整个零件"根因）：
            // 旧规则"触边类=背景"在零件占满画面时失效（零件触边被误判背景）。
            // 新规则：中心区域 9 点采样多数决（拍摄对准零件；多点采样避免
            // 中心恰在孔上误判）；兜底：不触边的类；再兜底：面积更大的类。
            var objectClass: [Bool]
            let cx = width / 2, cy = height / 2
            // 采样半径 min/8：太小会漏过小零件，太大（曾用 min/3）会越出零件
            // 到背景上（CI 测试暴露：60% 宽度的零件被判反）
            let radius = max(min(width, height) / 8, 1)
            let samples: [(Int, Int)] = [
                (cx, cy), (cx - radius, cy), (cx + radius, cy),
                (cx, cy - radius), (cx, cy + radius),
                (cx - radius, cy - radius), (cx + radius, cy - radius),
                (cx - radius, cy + radius), (cx + radius, cy + radius)
            ]
            let darkVotes = samples.reduce(0) { count, point in
                let x = min(max(point.0, 0), width - 1)
                let y = min(max(point.1, 0), height - 1)
                return count + (dark[y * width + x] ? 1 : 0)
            }
            if darkVotes >= 5 {
                objectClass = dark
            } else if darkVotes <= 4 {
                objectClass = light
            } else if !darkTouchesBorder {
                objectClass = dark
            } else if !lightTouchesBorder {
                objectClass = light
            } else {
                let darkCount = dark.reduce(0) { $0 + ($1 ? 1 : 0) }
                objectClass = darkCount >= width * height / 2 ? dark : light
            }
            guard let component = largestComponent(objectClass, width: width, height: height),
                  !component.isEmpty else { return nil }
            // 目标超过画布 90% = 无有效分割（如纯色图整幅被判为目标，CI 暴露）
            guard component.count < width * height * 9 / 10 else { return nil }
            return (objectClass, component)
        }

        // 自适应阈值路径
        let adaptive = adaptiveMask(fromGray: grid, width: width, height: height, offset: thresholdOffset)
        if let adaptiveResult = resolve(adaptive) {
            let ratio = Double(adaptiveResult.component.count) / Double(width * height)
            if ratio > 0.01, ratio < 0.9 {
                return adaptiveResult
            }
        }
        // Otsu 兜底
        let otsuDark = binarize(grid, threshold: otsuThreshold(grid))
        return resolve(otsuDark)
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
