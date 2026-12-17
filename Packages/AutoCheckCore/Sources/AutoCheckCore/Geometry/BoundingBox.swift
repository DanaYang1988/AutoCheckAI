import Foundation

/// 归一化边界框：坐标与尺寸均为 [0,1] 相对值，左上角为原点。
/// 相机竖拍图像须先在 App 层做方向归一化，再以"视觉正立图像"为坐标系构造。
public struct BoundingBox: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        // 越界输入视为上游 bug；钳制到 [0,1] 保证下游几何计算不会产生异常值
        self.x = min(max(x, 0), 1)
        self.y = min(max(y, 0), 1)
        self.width = min(max(width, 0), 1)
        self.height = min(max(height, 0), 1)
    }

    public var centerX: Double { x + width / 2 }
    public var centerY: Double { y + height / 2 }
    public var area: Double { width * height }
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    /// 与另一框的 IoU（交并比）。无交集为 0，全重叠为 1。
    public func iou(with other: BoundingBox) -> Double {
        let ix = max(0, min(x + width, other.x + other.width) - max(x, other.x))
        let iy = max(0, min(y + height, other.y + other.height) - max(y, other.y))
        let intersection = ix * iy
        let union = area + other.area - intersection
        guard union > 0 else { return 0 }
        return intersection / union
    }

    /// 两框中心的归一化欧氏距离。
    public func centerDistance(to other: BoundingBox) -> Double {
        let dx = centerX - other.centerX
        let dy = centerY - other.centerY
        return (dx * dx + dy * dy).squareRoot()
    }

    /// 本框中心点是否落在 other 内（"检测中心是否出 zone"判定依据）。
    public func centerIsInside(_ other: BoundingBox) -> Bool {
        centerX >= other.x && centerX <= other.x + other.width
            && centerY >= other.y && centerY <= other.y + other.height
    }
}
