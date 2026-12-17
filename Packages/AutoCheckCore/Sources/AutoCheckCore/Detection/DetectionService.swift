import Foundation

/// AI 识别服务协议：输入图像，输出检测批次。
///
/// 识别层与规则层严格分离：本协议的任何实现（演示器、未来的 Core ML 检测器）
/// 只负责"看到了什么"，绝不输出装配判定。
///
/// 实现约定：
/// - 模型版本号通过 DetectionBatch.modelVersion 输出，逐条留痕
/// - 演示实现必须以 "demo-" 前缀版本号 + isDemo=true 双重标记
public protocol DetectionService: Sendable {
    func detect(image: ImageInput) async throws -> DetectionBatch
}
