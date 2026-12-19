import Foundation
import UIKit

/// Hu 不变矩（经典图像形状描述子，旋转/平移/缩放不变）。
/// 纯 Swift 实现：轮廓点集 → 栅格化 → 几何矩 → 7 个 Hu 不变矩。
/// 用于轮廓比对检测（相似件区分/外形差异，零训练真实算法）。
struct HuMoments: Equatable, Sendable {
    /// 7 个不变矩（log 绝对值，数值稳定）
    var values: [Double]

    /// 从归一化轮廓点集计算（点集会被栅格化到 128×128 网格后求矩）
    init(points: [CGPoint], gridSize: Int = 128) {
        // 栅格化：点集 → 网格（先闭合多边形填充）
        var grid = [Bool](repeating: false, count: gridSize * gridSize)
        let scaled = points.map { CGPoint(x: $0.x * CGFloat(gridSize), y: $0.y * CGFloat(gridSize)) }
        // 填充多边形（扫描线：对每条边累计交点）
        guard scaled.count >= 3 else {
            values = [Double](repeating: 0, count: 7)
            return
        }
        for y in 0..<gridSize {
            var intersections: [Double] = []
            for i in 0..<scaled.count {
                let p1 = scaled[i]
                let p2 = scaled[(i + 1) % scaled.count]
                let y1 = Double(p1.y), y2 = Double(p2.y)
                let yLine = Double(y) + 0.5
                if (y1 <= yLine && y2 > yLine) || (y2 <= yLine && y1 > yLine) {
                    let t = (yLine - y1) / (y2 - y1)
                    intersections.append(Double(p1.x) + t * (Double(p2.x) - Double(p1.x)))
                }
            }
            intersections.sort()
            var index = 0
            while index + 1 < intersections.count {
                let xStart = max(0, Int(intersections[index].rounded(.down)))
                let xEnd = min(gridSize - 1, Int(intersections[index + 1].rounded(.down)))
                if xStart <= xEnd {
                    for x in xStart...xEnd {
                        grid[y * gridSize + x] = true
                    }
                }
                index += 2
            }
        }

        // 几何矩与中心矩
        var m00 = 0.0, m10 = 0.0, m01 = 0.0
        for y in 0..<gridSize {
            for x in 0..<gridSize where grid[y * gridSize + x] {
                m00 += 1
                m10 += Double(x)
                m01 += Double(y)
            }
        }
        guard m00 > 0 else {
            values = [Double](repeating: 0, count: 7)
            return
        }
        let cx = m10 / m00, cy = m01 / m00

        var mu20 = 0.0, mu02 = 0.0, mu11 = 0.0
        var mu30 = 0.0, mu03 = 0.0, mu21 = 0.0, mu12 = 0.0
        for y in 0..<gridSize {
            for x in 0..<gridSize where grid[y * gridSize + x] {
                let dx = Double(x) - cx, dy = Double(y) - cy
                mu20 += dx * dx
                mu02 += dy * dy
                mu11 += dx * dy
                mu30 += dx * dx * dx
                mu03 += dy * dy * dy
                mu21 += dx * dx * dy
                mu12 += dx * dy * dy
            }
        }
        let s = pow(m00, 1.0 + 1.0 / 2.0) // m00^(1+n/2)，n=2 阶
        let s3 = pow(m00, 1.0 + 3.0 / 2.0) // n=3 阶
        let n20 = mu20 / s, n02 = mu02 / s, n11 = mu11 / s
        let n30 = mu30 / s3, n03 = mu03 / s3, n21 = mu21 / s3, n12 = mu12 / s3

        // 7 个 Hu 不变矩
        let h1 = n20 + n02
        let h2 = (n20 - n02) * (n20 - n02) + 4 * n11 * n11
        let h3 = (n30 - 3 * n12) * (n30 - 3 * n12) + (3 * n21 - n03) * (3 * n21 - n03)
        let h4 = (n30 + n12) * (n30 + n12) + (n21 + n03) * (n21 + n03)
        let h5 = (n30 - 3 * n12) * (n30 + n12) * ((n30 + n12) * (n30 + n12) - 3 * (n21 + n03) * (n21 + n03))
            + (3 * n21 - n03) * (n21 + n03) * (3 * (n30 + n12) * (n30 + n12) - (n21 + n03) * (n21 + n03))
        let h6 = (n20 - n02) * ((n30 + n12) * (n30 + n12) - (n21 + n03) * (n21 + n03))
            + 4 * n11 * (n30 + n12) * (n21 + n03)
        let h7 = (3 * n21 - n03) * (n30 + n12) * ((n30 + n12) * (n30 + n12) - 3 * (n21 + n03) * (n21 + n03))
            - (n30 - 3 * n12) * (n21 + n03) * (3 * (n30 + n12) * (n30 + n12) - (n21 + n03) * (n21 + n03))

        values = [h1, h2, h3, h4, h5, h6, h7].map { $0 == 0 ? 0 : log(abs($0)) }
    }

    /// 与另一轮廓的相似度 [0,1]：7 维 log-Hu 向量的平均绝对差 → 指数衰减。
    /// 相同形状=1；旋转/平移/缩放不变性使其保持高位；不同形状显著下降。
    func similarity(to other: HuMoments) -> Double {
        guard values.count == 7, other.values.count == 7 else { return 0 }
        var totalDiff = 0.0
        for i in 0..<7 {
            totalDiff += abs(values[i] - other.values[i])
        }
        let meanDiff = totalDiff / 7.0
        return exp(-meanDiff / 2.5)
    }
}

/// 轮廓比对判定（真实算法，阈值待真机标定——见 Docs/device-verification-checklist.md）。
enum ReferenceMatchVerdict: String, Sendable {
    case ok, review, ng
}

enum ReferenceMatchRule {
    /// 相似度 → 判定：≥0.85 OK；0.55–0.85 复核；<0.55 NG
    static func verdict(similarity: Double) -> ReferenceMatchVerdict {
        if similarity >= 0.85 { return .ok }
        if similarity >= 0.55 { return .review }
        return .ng
    }
}
