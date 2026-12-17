import Testing
@testable import AutoCheckCore

struct GeometryTests {
    private let unit = BoundingBox(x: 0, y: 0, width: 1, height: 1)

    // MARK: - IoU

    @Test func iouFullyOverlappingIsOne() {
        let a = BoundingBox(x: 0.2, y: 0.2, width: 0.4, height: 0.4)
        // 浮点运算（0.6-0.2 等）存在舍入误差，比较用容差
        #expect(abs(a.iou(with: a) - 1.0) < 1e-9)
    }

    @Test func iouDisjointIsZero() {
        let a = BoundingBox(x: 0, y: 0, width: 0.2, height: 0.2)
        let b = BoundingBox(x: 0.8, y: 0.8, width: 0.2, height: 0.2)
        #expect(a.iou(with: b) == 0.0)
    }

    @Test func iouHalfOverlap() {
        // 两个 0.2x0.2 的框，水平重叠一半：交 0.02，并 0.06，IoU = 1/3
        let a = BoundingBox(x: 0.0, y: 0.0, width: 0.2, height: 0.2)
        let b = BoundingBox(x: 0.1, y: 0.0, width: 0.2, height: 0.2)
        #expect(abs(a.iou(with: b) - 1.0 / 3.0) < 1e-9)
    }

    @Test func iouTouchingEdgesIsZero() {
        // 边缘相切无交集面积
        let a = BoundingBox(x: 0, y: 0, width: 0.5, height: 0.5)
        let b = BoundingBox(x: 0.5, y: 0, width: 0.5, height: 0.5)
        #expect(a.iou(with: b) == 0.0)
    }

    @Test func iouWithEmptyBoxIsZero() {
        let a = BoundingBox(x: 0.5, y: 0.5, width: 0.1, height: 0.1)
        let empty = BoundingBox(x: 0, y: 0, width: 0, height: 0)
        #expect(a.iou(with: empty) == 0.0)
    }

    // MARK: - 中心与距离

    @Test func centerCoordinates() {
        let box = BoundingBox(x: 0.2, y: 0.4, width: 0.4, height: 0.2)
        #expect(abs(box.centerX - 0.4) < 1e-9)
        #expect(abs(box.centerY - 0.5) < 1e-9)
    }

    @Test func centerDistanceIsEuclidean() {
        let a = BoundingBox(x: 0, y: 0, width: 0.1, height: 0.1)   // 中心 (0.05, 0.05)
        let b = BoundingBox(x: 0.3, y: 0.4, width: 0.1, height: 0.1) // 中心 (0.35, 0.45)
        let expected = (0.3 * 0.3 + 0.4 * 0.4).squareRoot()
        #expect(abs(a.centerDistance(to: b) - expected) < 1e-9)
    }

    @Test func centerDistanceIsSymmetric() {
        let a = BoundingBox(x: 0.1, y: 0.2, width: 0.3, height: 0.3)
        let b = BoundingBox(x: 0.6, y: 0.7, width: 0.2, height: 0.2)
        #expect(abs(a.centerDistance(to: b) - b.centerDistance(to: a)) < 1e-12)
    }

    @Test func centerInsideZone() {
        let zone = BoundingBox(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        let inside = BoundingBox(x: 0.45, y: 0.45, width: 0.05, height: 0.05)
        let outside = BoundingBox(x: 0.1, y: 0.1, width: 0.05, height: 0.05)
        #expect(inside.centerIsInside(zone))
        #expect(!outside.centerIsInside(zone))
    }

    // MARK: - 构造钳制

    @Test func initClampsNegativeValues() {
        let box = BoundingBox(x: -0.5, y: -0.1, width: -1, height: -2)
        #expect(box.x == 0 && box.y == 0 && box.width == 0 && box.height == 0)
    }

    @Test func initClampsValuesAboveOne() {
        let box = BoundingBox(x: 1.5, y: 2, width: 3, height: 4)
        #expect(box.x == 1 && box.y == 1 && box.width == 1 && box.height == 1)
    }

    @Test func initKeepsValidValues() {
        let box = BoundingBox(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        #expect(box.x == 0.1 && box.y == 0.2 && box.width == 0.3 && box.height == 0.4)
    }

    @Test func isEmptyWhenZeroSized() {
        #expect(BoundingBox(x: 0.5, y: 0.5, width: 0, height: 0.1).isEmpty)
        #expect(!unit.isEmpty)
    }
}
