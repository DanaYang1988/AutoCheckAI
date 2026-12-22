import Foundation

/// 模板区域匹配（零均值归一化互相关 NCC）：
/// 把模板的框选区域当"图样"，在检测图中滑动搜索最佳位置——
/// 不受背景杂物/光照整体偏移影响（真实照片离线评估暴露全局分割
/// 在杂乱背景下不稳定：同一零件占比 4.5%~89% 波动）。
/// 纯数组运算，CI 可测。
enum TemplateMatcher {

    /// 在检测图中定位模板（返回最佳偏移 + 归一化互相关分数 0-1）。
    /// - Parameters:
    ///   - step: 搜索步长（2 = 半像素网格，速度/精度平衡）
    static func locate(
        template: [Float], templateWidth: Int, templateHeight: Int,
        in image: [Float], imageWidth: Int, imageHeight: Int,
        step: Int = 2
    ) -> (x: Int, y: Int, score: Double)? {
        guard templateWidth > 2, templateHeight > 2,
              imageWidth >= templateWidth, imageHeight >= templateHeight,
              template.count == templateWidth * templateHeight,
              image.count == imageWidth * imageHeight else { return nil }

        // 模板零均值 + 范数
        let tMean = template.reduce(0, +) / Float(template.count)
        let tNorm = sqrt(template.reduce(0) { $0 + ($1 - tMean) * ($1 - tMean) })
        guard tNorm > 1e-6 else { return nil }

        // 图像积分图（均值/方差 O(1) 窗口查询）
        var integral = [Double](repeating: 0, count: (imageWidth + 1) * (imageHeight + 1))
        var integralSq = [Double](repeating: 0, count: (imageWidth + 1) * (imageHeight + 1))
        for y in 0..<imageHeight {
            var rowSum = 0.0
            var rowSqSum = 0.0
            for x in 0..<imageWidth {
                let v = Double(image[y * imageWidth + x])
                rowSum += v
                rowSqSum += v * v
                let idx = (y + 1) * (imageWidth + 1) + x + 1
                integral[idx] = integral[y * (imageWidth + 1) + x + 1] + rowSum
                integralSq[idx] = integralSq[y * (imageWidth + 1) + x + 1] + rowSqSum
            }
        }
        func windowStats(_ x: Int, _ y: Int) -> (sum: Double, sqSum: Double) {
            let x1 = x + templateWidth, y1 = y + templateHeight
            let a = y * (imageWidth + 1) + x
            let b = y * (imageWidth + 1) + x1
            let c = y1 * (imageWidth + 1) + x
            let d = y1 * (imageWidth + 1) + x1
            return (integral[d] - integral[b] - integral[c] + integral[a],
                    integralSq[d] - integralSq[b] - integralSq[c] + integralSq[a])
        }

        let count = templateWidth * templateHeight
        var best: (x: Int, y: Int, score: Double)?
        for y in stride(from: 0, through: imageHeight - templateHeight, by: step) {
            for x in stride(from: 0, through: imageWidth - templateWidth, by: step) {
                let (sum, sqSum) = windowStats(x, y)
                let mean = sum / Double(count)
                let variance = max(sqSum / Double(count) - mean * mean, 0)
                // 标准 NCC：score = Σ(tv−tMean)(iv−iMean) / (‖t‖ × ‖i‖)
                // ‖i‖ = sqrt(Σ(iv−iMean)²) = sqrt(variance × count)
                let windowNorm = sqrt(variance * Double(count))
                guard windowNorm > 1e-6 else { continue }
                var dot = 0.0
                for ty in 0..<templateHeight {
                    for tx in 0..<templateWidth {
                        let tv = Double(template[ty * templateWidth + tx]) - Double(tMean)
                        let iv = Double(image[(y + ty) * imageWidth + x + tx]) - mean
                        dot += tv * iv
                    }
                }
                let score = dot / (Double(tNorm) * windowNorm)
                if best == nil || score > best!.score {
                    best = (x, y, score)
                }
            }
        }
        guard let best else { return nil }
        // 分数归一到 [0,1]（NCC 理论区间 [-1,1]）
        return (best.x, best.y, max(0, min(1, (best.score + 1) / 2)))
    }
}
