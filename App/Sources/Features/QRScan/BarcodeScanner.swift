import Foundation
import UIKit
import Vision

/// 拍照式条码识别（Vision VNDetectBarcodesRequest）。
/// 取代 AVCaptureMetadataOutput 直播扫描：真机（iPadOS 26 环境）实测元数据
/// 输出链路不派发结果，且无法在 CI 验证；Vision 与轮廓提取同一套框架、
/// 真机已验证可用，且可在 macOS CI 上对打包的测试码图做真实解码断言
/// （见 AppTests/BarcodeScanTests.swift）。
enum BarcodeScanner {
    struct ScanResult: Sendable {
        var content: String
        var symbologyName: String
    }

    /// 支持的码制（协议第 6 条二维码 + 工业常用条形码）。
    /// 注：Vision 中 Interleaved2of5 的符号名为 .i2of5。
    static let symbologies: [VNBarcodeSymbology] = [
        .qr, .aztec, .pdf417, .dataMatrix,
        .code128, .code39, .code93,
        .ean13, .ean8, .upce, .itf14, .i2of5
    ]

    /// 从图像解码全部条码（同步，Vision perform 为同步 API）。
    /// 无识别结果返回空数组；调用方决定提示"未识别"。
    static func decode(image: UIImage) -> [ScanResult] {
        guard let cgImage = image.cgImage else { return [] }
        let request = VNDetectBarcodesRequest()
        request.symbologies = symbologies
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        return (request.results ?? []).compactMap { observation in
            guard let payload = observation.payloadStringValue else { return nil }
            return ScanResult(content: payload, symbologyName: observation.symbology.displayName)
        }
    }
}

extension VNBarcodeSymbology {
    /// 码制显示名（协议/技术术语，不本地化）
    var displayName: String {
        switch self {
        case .qr: "QR 二维码"
        case .ean13: "EAN-13"
        case .ean8: "EAN-8"
        case .upce: "UPC-E"
        case .code128: "Code128"
        case .code39: "Code39"
        case .code93: "Code93"
        case .itf14: "ITF-14"
        case .i2of5: "Interleaved2of5"
        case .dataMatrix: "DataMatrix"
        case .pdf417: "PDF417"
        case .aztec: "Aztec"
        default: rawValue
        }
    }
}
