import Foundation

/// 像素访问抽象：Core 不接触 CGImage/CVPixelBuffer，
/// App 层把相机图像转换为该接口后传入（平台无关性的关键）。
public protocol PixelAccess: Sendable {
    var width: Int { get }
    var height: Int { get }
    /// 灰度值 0...255
    func luminance(x: Int, y: Int) -> UInt8
}

/// 图像元数据。exifOrientationRaw 为 EXIF 方向值（1-8）；
/// App 层必须先做方向归一化，再以"视觉正立图像"构造 ImageInput。
public struct ImageMetadata: Codable, Hashable, Sendable {
    public var capturedAt: Date
    public var exifOrientationRaw: Int

    public init(capturedAt: Date = Date(), exifOrientationRaw: Int = 1) {
        self.capturedAt = capturedAt
        self.exifOrientationRaw = exifOrientationRaw
    }
}

/// 检测服务输入：像素 + 元数据。
/// 注意：不含 Codable（PixelAccess 为存在类型），落库的是 DetectionBatch/InspectionResult。
public struct ImageInput: Sendable {
    public var pixels: any PixelAccess
    public var metadata: ImageMetadata

    public init(pixels: any PixelAccess, metadata: ImageMetadata = ImageMetadata()) {
        self.pixels = pixels
        self.metadata = metadata
    }
}

/// 内存灰度图像：测试与 CLI 用的参考实现。
public struct GrayImageBuffer: PixelAccess, Sendable {
    public let width: Int
    public let height: Int
    private let data: [UInt8]

    public init(width: Int, height: Int, data: [UInt8]) {
        precondition(width >= 0 && height >= 0, "尺寸不能为负")
        precondition(data.count == width * height, "数据长度必须等于 width*height")
        self.width = width
        self.height = height
        self.data = data
    }

    public init(width: Int, height: Int, fill: UInt8) {
        self.init(width: width, height: height, data: [UInt8](repeating: fill, count: width * height))
    }

    public func luminance(x: Int, y: Int) -> UInt8 {
        data[y * width + x]
    }
}
