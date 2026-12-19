# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 项目

AutoCheck AI：iPhone 拍照识别汽车白车身/总装零部件，检测漏装/错装/多装/少装/相似件/位置/方向的工业 AI 检测 App。Swift + SwiftUI + AVFoundation + Vision + Core ML（预留）+ SwiftData，iOS 17+，中英双语。开发机是 Windows（无 Mac）：Core 逻辑本机 swift test 验证，iOS App 层编译由 GitHub Actions macOS runner 验证。详见 Docs/architecture.md、Docs/rule-engine.md。

## 常用命令

- Core 单测（Windows/Mac 均可）：`cd Packages/AutoCheckCore && swift test`
- CLI 端到端演示（M3 起）：`cd Packages/AutoCheckCLI && swift run AutoCheckCLI --help`
- Mac 生成工程并编译：`xcodegen generate` 后 `xcodebuild -project AutoCheckAI.xcodeproj -scheme AutoCheckAI -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`
- CI：.github/workflows/core-windows.yml（Windows swift test）、ios-macos.yml（macOS xcodegen+xcodebuild）

## 架构铁律

1. **Core 边界**：Packages/AutoCheckCore 只准 import Foundation（Codable/JSON/Date/UUID/Data）+ 标准库，禁止 SwiftUI/UIKit/Vision/CoreML/SwiftData/AVFoundation/Accelerate——Windows swift test 编译不过即违规。
2. **识别与规则分离**：AI 检测走 `DetectionService` 协议（只输出检测）；一切装配判定只在 `DefaultRuleEngine` 纯函数，禁止散落 UI/ViewModel。
3. **低置信度绝不自动 OK**：任何 lowConfidence 问题存在时 verdict 封顶 review，由聚合函数硬保证，勿绕过。
4. **演示模式诚实**：演示检测器输出 isDemo=true、模型版本 `demo-scripted-1.0.0`（demo- 前缀），UI 橙色横幅 + 历史"演示"章。禁止虚构检测结果冒充真实。
5. **记录留痕**：每条记录同时存 ruleSetVersion + modelVersion + isDemo + 图片相对路径；图片存 Application Support/Inspections/，DB 只存相对路径（iOS 重装容器 UUID 会变），不存 blob。
6. **工程结构只改 project.yml**：.xcodeproj 是 xcodegen 生成物，不入库、不手改。
7. **种子数据**：App/Sources/Resources/SeedData/ 下 JSON 由 Core 解码校验；修改后跑 swift test。

## 里程碑

M0-M7 代码完成，阶段三试点已跑通（采集模式/试点训练/ONNX→Core ML 导出/PILOT 车型闭环/相似件细分类/轮廓比对模式，版本 0.4.0），真机标定与生产数据重训待后续。M1-M4（Core）已 Windows swift test 验证；M5-M6（App 层）已 macOS CI 编译验证。每里程碑先说明方案再编码，完成判据见 README 与计划。

## AI 模块约定（阶段二起，契约冻结）

- 模型契约冻结于 Docs/ai-training-pipeline.md（NMS 在模型内执行、[N,7] 七字段、左上原点、
  类别名=PartID+unknown、三套预处理）；解析器绝不猜测——任何异常输出抛 invalidOutput
- 模型自带标签文件 Models/{name}-labels.txt 为类别唯一事实源，加载时校验规则集全覆盖
- @Model 实体跨任务传递必须映射 AIModelRegistration（Sendable 快照）
- 真实分支失败绝不回退演示识别；演示数据 isDemo 全程标记
- 三段耗时（预处理/推理/后处理）分别计时上报自检

## 新增约定（M6 起）

- 检测链路导航：WorkbenchView 持有 [WorkbenchRoute] 路径 + InspectionFlowModel（@Observable）流程数据；路径只描述步骤，数据不放导航参数
- 质量门失败仍要检测：InspectionFlowModel 在引擎结果上附加 imageQualityPoor 问题并把裁决抬到至少 review（判定矩阵第 14 行，App 侧组合，引擎保持纯）
- 图片坐标：所有归一化坐标以"视觉正立图像"为基准（UIImage.normalizedOrientation 先归一化），否则竖拍图检测框画歪
- vImage Planar8 卷积输出饱和钳制+边界伪值：质量门阈值须按真机标定；跨实现对照测试只验证"阶"
