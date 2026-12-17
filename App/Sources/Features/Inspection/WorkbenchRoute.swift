import Foundation

/// 工作台检测链路的导航步骤（流程数据在 InspectionFlowModel，路径只描述步骤）。
enum WorkbenchRoute: Hashable {
    case vehicleSelection
    case checklist
    case camera
    case qualityGate
    case preview
    case inspectionResult
}
