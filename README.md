# AutoCheck AI

通过 iPhone 摄像头拍照，识别汽车白车身与总装零部件，自动检测**漏装、错装、多装、少装、相似零件、安装位置与方向**的工业 AI 质量检测 App。

> ⚠️ **演示模式声明**：当前阶段尚未接入真实训练模型。App 内置"演示检测器"按可选场景脚本（正常/漏装/错装/相似件/遮挡/多装/位置偏移/方向装反）生成检测输入，界面全程显示橙色"演示模式"横幅，历史记录带"演示"章，演示数据绝不与真实检测结果混淆。**规则引擎（装配判定逻辑）是真实完整实现**，与识别层完全分离。

## 技术栈

Swift · SwiftUI · AVFoundation · Vision · Core ML（预留）· SwiftData · iOS 17+ · 中英双语

## 核心原则

- **识别与规则分离**：AI 检测器（`DetectionService` 协议，可替换）只输出检测框、置信度与 top-K 候选；装配判定全部由规则引擎（`DefaultRuleEngine` 纯函数）完成
- **低置信度绝不自动 OK**：任何低置信问题存在时裁决封顶为"需要复核"，由聚合函数硬保证
- **区分三种"没有"**：未检测到 / 被遮挡 / 真正漏装（锚点件机制，见 Docs/rule-engine.md）
- **全程留痕**：每条记录保存图片、时间、车型、规则版本、模型版本、演示标记
- **本地优先**：原始图片只存本机（Application Support/Inspections/），默认不上传云端

## 目录结构

```
AutoCheckAI/
├── project.yml                  # XcodeGen 工程定义（.xcodeproj 生成物不入库）
├── .github/workflows/           # core-windows.yml（swift test）+ ios-macos.yml（编译后盾）
├── Docs/                        # 架构 / 规则矩阵 / 环境搭建 / 真机验证清单
├── Packages/
│   ├── AutoCheckCore/           # 纯逻辑 SPM 包（Windows 可编译验证）
│   │   ├── Sources/AutoCheckCore/    # Domain/Geometry/Detection/Quality/Rules/Demo/Records
│   │   └── Tests/AutoCheckCoreTests/ # 规则引擎全矩阵等单测
│   └── AutoCheckCLI/            # 命令行端到端演示（M3 起）
└── App/
    ├── Sources/                 # SwiftUI Features + Infrastructure（SwiftData/ImageStore）
    │   └── Resources/           # Assets / Localizable.xcstrings（en+zh-Hans）/ SeedData
    └── Tests/                   # AppTests（仅 Mac 可跑）
```

## 开发

### Windows（主开发机，验证 Core 逻辑）

1. 安装 VS 2022 Build Tools（C++ 工作负载）+ Swift 工具链（步骤见 `Docs/windows-setup.md`）
2. 运行 Core 全量单测：

```
cd Packages/AutoCheckCore
swift test
```

3. 无 UI 端到端演示（M3 起）：

```
cd Packages/AutoCheckCLI
swift run AutoCheckCLI --help
```

### Mac（编译 iOS App）

```
brew install xcodegen
xcodegen generate
xcodebuild -project AutoCheckAI.xcodeproj -scheme AutoCheckAI \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

工程结构变更只改 `project.yml`，不要手改 `.xcodeproj`。

### CI（GitHub Actions）

- `core-windows.yml`：Windows 跑 Core 单测（每次推送）
- `ios-macos.yml`：macOS 生成工程并编译/测试 App 层（公开仓库免费）

## 文档

| 文档 | 内容 |
|---|---|
| Docs/architecture.md | 分层架构、模块职责、边界铁律、Core ML 接入点 |
| Docs/rule-engine.md | 装配判定矩阵（漏装/少装/多装/错装/相似件/位置/方向/遮挡） |
| Docs/windows-setup.md | Windows Swift 环境搭建步骤 |
| Docs/device-verification-checklist.md | 待真机验证清单（相机/vImage/阈值标定） |

## 路线图

- **阶段一（代码 + CI 验收完成，待真机验收）**：首页 Dashboard（开始检测/车型管理/零件库/检测记录）✔ 车型分组选择（白车身/总装）✔ 零件库（演示占位图/标准数量）✔ 相机采集（CameraService 独立封装：点击对焦/原图特写切换/拍摄提示/分辨率门）✔ 质量门 ✔ 图片预览 ✔ 结果页（检测框叠加 + 零件明细表 + 问题清单）✔ 规则模拟判断（8 演示场景，全程标注演示模式）✔ 历史记录（异常摘要/详情/快照渲染）✔ 模型版本管理 ✔ 中英双语 ✔
- **阶段二（AI 架构 + CI 验收完成，真实模型未接入）**：`AIInferenceService` 协议（检测/细分类/特征提取/轮廓四能力，不支持明确报错）✔ 模型注册表（登记+标签文件+契约校验）✔ 输出解析器（NMS/softmax/embedding，NaN/Inf/越界/概率和异常一律拒绝）✔ Core ML 检测/分类/特征服务骨架 ✔ Vision 轮廓服务（真实可用）✔ 真实检测分支接入（模型缺失双语文案）✔ 模型自检（三段耗时）✔ 训练导出规范 `Docs/ai-training-pipeline.md` ✔
- **阶段三**：现场数据采集、模型训练（PyTorch）与 Core ML 导出（按 ai-training-pipeline.md 契约）、真机标定（质量门阈值等）

### 验证状态

| 验证项 | 状态 |
|---|---|
| Core 单元测试（规则引擎/演示器/质量门/序列化） | ✅ 106/106（Windows 本机 + Windows CI） |
| App 层编译 | ✅ macOS CI（Xcode 16.4 / iOS 18 模拟器） |
| AppTests 全量（容器双模式/种子导入/分辨率门/vImage 金值对照/AI 管道 20 例） | ✅ 35/35（macOS CI，SHA 校验一致） |
| 真实模型 | ❌ 未接入（Models/ 无模型文件；App 明确提示并拒绝运行，不伪装识别成功） |
| 真机验收 | ☐ 待 Mac（见 `Docs/iphone-device-testing.md` 的 17 项手动清单） |

> ⚠️ **演示模式声明**：当前阶段未接入真实训练模型。App 内置"演示检测器"按可选场景脚本生成检测输入，界面全程显示橙色"演示模式"横幅，历史记录带"演示"章，演示数据绝不与真实检测结果混淆。**规则引擎（装配判定）是真实完整实现**，与识别层完全分离。
