import Foundation
import AutoCheckCore

// AutoCheckCLI：无 UI 端到端演示——"规则集 JSON → 场景化演示检测 → 规则引擎判定 → 结果 JSON"。
// 在 Windows/Mac/Linux 上均可运行，用于验证规则引擎全链路与规则集数据合法性。
//
// 用法：
//   swift run AutoCheckCLI --ruleset <path.json> [--scenario normal] [--seed 44236]
//   swift run AutoCheckCLI --list-scenarios
//   swift run AutoCheckCLI --ruleset <path.json> --validate

let arguments = Array(CommandLine.arguments.dropFirst())

func usage() -> String {
    """
    AutoCheckCLI — AutoCheck AI 检测链路命令行演示

    用法:
      AutoCheckCLI --ruleset <规则集JSON路径> [--scenario <场景名>] [--seed <整数>]
      AutoCheckCLI --ruleset <规则集JSON路径> --validate
      AutoCheckCLI --list-scenarios

    场景: \(ScriptedScenario.allCases.map(\.rawValue).joined(separator: " "))
    """
}

func value(after flag: String) -> String? {
    guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
        return nil
    }
    return arguments[index + 1]
}

if arguments.contains("--help") || arguments.isEmpty {
    print(usage())
    Foundation.exit(0)
}

if arguments.contains("--list-scenarios") {
    for scenario in ScriptedScenario.allCases {
        print(scenario.rawValue)
    }
    Foundation.exit(0)
}

guard let rulesetPath = value(after: "--ruleset") else {
    FileHandle.standardError.write(Data("错误：缺少 --ruleset 参数\n".utf8))
    print(usage())
    Foundation.exit(2)
}

func loadRuleSet(from path: String) throws -> AssemblyRuleSet {
    guard let data = FileManager.default.contents(atPath: path) else {
        throw RuleSetValidationError("无法读取规则集文件：\(path)")
    }
    return try JSONDecoder().decode(AssemblyRuleSet.self, from: data)
}

do {
    let ruleSet = try loadRuleSet(from: rulesetPath)
    try RuleSetValidator.validate(ruleSet)
    print("规则集校验通过：\(ruleSet.vehicleModelCode) v\(ruleSet.version)，期望件 \(ruleSet.expectations.count) 项")

    if arguments.contains("--validate") {
        Foundation.exit(0)
    }

    let scenario = value(after: "--scenario").flatMap(ScriptedScenario.init(rawValue:)) ?? .normal
    let seed = value(after: "--seed").flatMap(UInt64.init) ?? 0xACED

    let service = ScriptedDemoDetectionService(ruleSet: ruleSet, scenario: scenario, seed: seed)
    let image = ImageInput(pixels: GrayImageBuffer(width: 640, height: 480, fill: 128))
    let batch = try await service.detect(image: image)

    let result = DefaultRuleEngine().evaluate(
        batch: batch,
        ruleSet: ruleSet,
        config: .standard
    )

    print("场景: \(scenario.rawValue)  模型: \(batch.modelVersion)  演示模式: \(batch.isDemo)")
    print("裁决: \(result.verdict.rawValue)  问题数: \(result.issues.count)")
    for issue in result.issues {
        print("  - [\(issue.severity.rawValue)] \(issue.kind.rawValue) 零件=\(issue.partID.rawValue)")
    }
    print("实检数量: \(result.counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let json = String(data: try encoder.encode(result), encoding: .utf8) {
        print("\n--- 结果 JSON ---")
        print(json)
    }
} catch {
    FileHandle.standardError.write(Data("错误：\(error)\n".utf8))
    Foundation.exit(1)
}
