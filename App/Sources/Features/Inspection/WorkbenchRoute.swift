import Foundation

/// 首页导航步骤（检测流程步骤 + 管理类页面）。
/// 检测流程数据在 InspectionFlowModel，路径只描述步骤。
enum WorkbenchRoute: Hashable {
    // 检测流程
    case vehicleSelection
    case checklist
    case camera
    case qualityGate
    case preview
    case inspectionResult
    // 管理类页面
    case vehicleManagement
    case partsLibrary
    case history
    // 数据采集（阶段三 A）
    case collection
    // 扫码检测（协议第 6 条）
    case qrScan
    // 轮廓比对检测（零训练真实算法）
    case referenceMatch
}
