import Foundation

/// 规则引擎协议：识别层输出（DetectionBatch）+ 规则集 + 阈值 → 检测结论。
/// 纯函数语义：同输入必同输出（inspectedAt 除外），不持有状态。
public protocol RuleEngine: Sendable {
    func evaluate(
        batch: DetectionBatch,
        ruleSet: AssemblyRuleSet,
        config: RuleEngineConfig,
        inspectedAt: Date
    ) -> InspectionResult
}
