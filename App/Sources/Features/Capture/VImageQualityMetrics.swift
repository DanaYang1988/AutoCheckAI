import Accelerate
import Foundation
import AutoCheckCore

/// vImage 加速的质量指标实现（App 层）。
///
/// 与 Core 的 NaiveImageMetrics 算法一致（后者在 Windows 上验证数学正确性），
/// 差异点：vImage Planar8 卷积输出饱和钳制（负值截为 0），因此拉普拉斯方差绝对值
/// 与朴素实现不同——跨实现对照测试只验证"阶"（平坦图都≈0、棋盘图都很大），
/// 质量门阈值需按本实现真机标定（见 Docs/device-verification-checklist.md #1/#2）。
struct VImageQualityMetrics: ImageMetricProvider {
    /// 3x3 拉普拉斯卷积核（[0,1,0; 1,-4,1; 0,1,0]）
    private static let laplacianKernel: [Int16] = [0, 1, 0, 1, -4, 1, 0, 1, 0]

    func computeMetrics(pixels: any PixelAccess, in roi: BoundingBox?) -> ImageQualityMetrics {
        let width = pixels.width
        let height = pixels.height

        // PixelAccess → 连续灰度缓冲
        var source = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                source[y * width + x] = pixels.luminance(x: x, y: y)
            }
        }

        // ROI（归一化 → 像素矩形），与 NaiveImageMetrics 完全一致的映射
        var x0 = 0, y0 = 0
        var x1 = width, y1 = height
        if let roi = roi {
            x0 = min(width, max(0, Int(roi.x * Double(width))))
            y0 = min(height, max(0, Int(roi.y * Double(height))))
            x1 = min(width, max(0, Int((roi.x + roi.width) * Double(width))))
            y1 = min(height, max(0, Int((roi.y + roi.height) * Double(height))))
        }
        guard x1 > x0, y1 > y0 else {
            return ImageQualityMetrics(laplacianVariance: 0, meanBrightness: 0, clippedPixelRatio: 1)
        }

        // vImage 拉普拉斯卷积（全图）。缓冲区指针仅在闭包内使用，卷积结果落 destData。
        var destData = [UInt8](repeating: 0, count: width * height)
        source.withUnsafeMutableBufferPointer { srcPtr in
            destData.withUnsafeMutableBufferPointer { destPtr in
                var srcBuffer = vImage_Buffer(
                    data: srcPtr.baseAddress,
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: width
                )
                var destBuffer = vImage_Buffer(
                    data: destPtr.baseAddress,
                    height: vImagePixelCount(height),
                    width: vImagePixelCount(width),
                    rowBytes: width
                )
                var kernel = Self.laplacianKernel
                kernel.withUnsafeMutableBufferPointer { kernelPtr in
                    // Xcode 26 SDK：vImageConvolve_Planar8 在 tempBuffer 后新增
                    // srcOffsetToROI_X/Y，flags 移到末尾；
                    // Xcode 16 及更早 SDK：无这两个参数，flags 在第 4 位。
                    #if swift(>=6.2)
                    let sizeQuery = vImageConvolve_Planar8(
                        &srcBuffer, &destBuffer, nil, 0, 0,
                        kernelPtr.baseAddress, 3, 3, 1, 0,
                        vImage_Flags(kvImageGetTempBufferSize)
                    )
                    let tempBuffer = malloc(max(Int(sizeQuery), 1024))
                    defer { free(tempBuffer) }
                    vImageConvolve_Planar8(
                        &srcBuffer, &destBuffer, tempBuffer, 0, 0,
                        kernelPtr.baseAddress, 3, 3, 1, 0,
                        vImage_Flags(kvImageBackgroundColorFill)
                    )
                    #else
                    let sizeQuery = vImageConvolve_Planar8(
                        &srcBuffer, &destBuffer, nil,
                        vImage_Flags(kvImageGetTempBufferSize),
                        kernelPtr.baseAddress, 3, 3, 1, 0
                    )
                    let tempBuffer = malloc(max(Int(sizeQuery), 1024))
                    defer { free(tempBuffer) }
                    vImageConvolve_Planar8(
                        &srcBuffer, &destBuffer, tempBuffer,
                        vImage_Flags(kvImageBackgroundColorFill),
                        kernelPtr.baseAddress, 3, 3, 1, 0
                    )
                    #endif
                }
            }
        }

        // ROI 内的拉普拉斯方差
        var lapSum = 0.0
        var lapSumSquares = 0.0
        var lapCount = 0.0
        if x1 - x0 >= 3, y1 - y0 >= 3 {
            for y in (y0 + 1)..<(y1 - 1) {
                for x in (x0 + 1)..<(x1 - 1) {
                    let v = Double(destData[y * width + x])
                    lapSum += v
                    lapSumSquares += v * v
                    lapCount += 1
                }
            }
        }
        let lapMean = lapCount > 0 ? lapSum / lapCount : 0
        let lapVariance = lapCount > 0 ? max(0, lapSumSquares / lapCount - lapMean * lapMean) : 0

        // ROI 内的亮度均值与截断占比
        var brightSum = 0.0
        var clipped = 0
        var total = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let v = source[y * width + x]
                brightSum += Double(v)
                if v == 0 || v == 255 {
                    clipped += 1
                }
                total += 1
            }
        }

        return ImageQualityMetrics(
            laplacianVariance: lapVariance,
            meanBrightness: brightSum / Double(total),
            clippedPixelRatio: Double(clipped) / Double(total)
        )
    }
}
