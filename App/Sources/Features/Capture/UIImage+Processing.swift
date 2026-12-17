import UIKit
import AutoCheckCore

extension UIImage {
    /// EXIF 方向归一化：竖拍/旋转图像重绘为视觉正立方向。
    /// 后续质量门、检测、结果框叠加全部以"视觉正立图像"为坐标系，
    /// 否则归一化检测框会在竖拍图上画歪（见 Docs/architecture.md 相机坑）。
    func normalizedOrientation() -> UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// 灰度像素缓冲（供质量门与检测服务使用，8 位单通道）。
    func grayPixelBuffer() -> GrayImageBuffer? {
        guard let cgImage = cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        var data = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &data,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        // CG 坐标系原点在左下，翻转后绘制使行序与 GrayImageBuffer 一致（y=0 在顶部）
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        return GrayImageBuffer(width: width, height: height, data: data)
    }

    /// 缩略图 JPEG（最长边 maxDimension）
    func thumbnailJPEGData(maxDimension: CGFloat = 400, quality: CGFloat = 0.7) -> Data? {
        let longest = max(size.width, size.height)
        guard longest > maxDimension else {
            return jpegData(compressionQuality: quality)
        }
        let ratio = maxDimension / longest
        let newSize = CGSize(width: size.width * ratio, height: size.height * ratio)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        let scaled = renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }
        return scaled.jpegData(compressionQuality: quality)
    }
}
