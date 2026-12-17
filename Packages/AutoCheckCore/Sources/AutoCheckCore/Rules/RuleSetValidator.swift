import Foundation

/// 规则集校验错误。
public struct RuleSetValidationError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// 规则集数据合法性校验：种子数据导入 App 前、CLI 加载规则集前必须通过。
/// 注意：BoundingBox 构造时已钳制越界值，因此 zone 越界表现为"零尺寸 zone"，
/// 由 isEmpty 检查捕获。
public enum RuleSetValidator {
    public static func validate(_ ruleSet: AssemblyRuleSet) throws {
        var errors: [String] = []

        if ruleSet.version.trimmingCharacters(in: .whitespaces).isEmpty {
            errors.append("版本号为空")
        }
        if ruleSet.vehicleModelCode.isEmpty {
            errors.append("车型代号为空")
        }
        if ruleSet.expectations.isEmpty {
            errors.append("期望零件清单为空")
        }

        // 零件重复定义
        let grouped = Dictionary(grouping: ruleSet.expectations, by: \.partID)
        for (partID, expectations) in grouped where expectations.count > 1 {
            errors.append("零件 \(partID) 重复定义")
        }

        for expectation in ruleSet.expectations {
            let partID = expectation.partID
            if expectation.requiredCount < 1 {
                errors.append("\(partID) 期望数量须 ≥ 1")
            }
            if expectation.similarPartIDs.contains(partID) {
                errors.append("\(partID) 相似件清单包含自身")
            }
            if let zone = expectation.zone, zone.isEmpty {
                errors.append("\(partID) 的 zone 为空或越界")
            }
            if expectation.orientationToleranceDegrees < 0 {
                errors.append("\(partID) 方向容差不能为负")
            }
            // 相似件清单双向维护（仅当相似件也是本规则集的期望件时检查）
            for similar in expectation.similarPartIDs {
                if let similarExpectation = ruleSet.expectations.first(where: { $0.partID == similar }),
                   !similarExpectation.similarPartIDs.contains(partID) {
                    errors.append("相似件清单未双向维护：\(partID) ↔ \(similar)")
                }
            }
        }

        guard errors.isEmpty else {
            throw RuleSetValidationError(errors.joined(separator: "；"))
        }
    }
}
