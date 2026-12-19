# AutoCheck AI 架构文档

## 1. 分层架构

```
┌─────────────────────────── App 层（iOS，Mac 编译） ───────────────────────────┐
│ SwiftUI Features（登录/工作台/车型/零件库/相机/结果/历史/设置）                    │
│ AVFoundation 相机 + vImage 质量指标计算   |   SwiftData 持久化 + ImageStore 落盘  │
│ VN/CoreML 检测器（阶段二接入）             |   L10n 双语（String Catalog）         │
└────────────────────────────────────┬─────────────────────────────────────────┘
                                     │ 依赖（SPM）
┌────────────────────────────────────▼─────────────────────────────────────────┐
│ AutoCheckCore（纯 Swift，Windows swift test 可验证）                             │
│ Domain 类型 / Geometry(IoU) / Detection 协议与类型 / QualityGate 判定            │
│ DefaultRuleEngine 规则引擎 / ScriptedDemoDetectionService 演示检测器             │
│ InspectionResult 版本化 JSON 序列化                                            │
└──────────────────────────────────────────────────────────────────────────────┘
```

## 2. 边界铁律

- Core 只准 import **Foundation（Codable/JSON/Date/UUID/Data）+ 标准库**。
  禁止 SwiftUI/UIKit/Vision/CoreML/SwiftData/AVFoundation/Accelerate。
  "Windows 上 `swift test` 编译通过" 就是这条边界的最强校验。
- 平台相关能力以协议注入 Core：图像像素经 `PixelAccess` 抽象进入，
  质量指标的计算在 App 层（vImage）、**判定**在 Core（`QualityGate`）。
- 一切装配判定只存在于 `DefaultRuleEngine`，禁止散落在 UI 或 ViewModel。

## 3. 数据流

```
拍照 → 质量门（不合格→显示原因引导重拍，不进入检测）
     → DetectionService.detect（协议，可替换；演示器/未来 Core ML 实现）
     → DefaultRuleEngine.evaluate（纯函数：检测批 + 规则集 + 阈值配置）
     → InspectionResult（ok/review/ng + 问题清单 + 检测快照）
     → 落库：图片存 Application Support/Inspections/{id}.jpg，
            结果以 JSON 快照存入 InspectionRecordEntity.resultJSON
```

## 4. 模块职责（Core 包）

| 目录 | 职责 |
|---|---|
| Domain | PartID、InspectionVerdict(ok/review/ng)、ViolationKind、Severity(error/warning)、OcclusionState |
| Geometry | BoundingBox（归一化 [0,1]）、IoU、中心距 |
| Detection | PartDetection（top-1 + top-K 候选 + 遮挡 + 方向 + 模型版本）、DetectionBatch（含 isDemo 硬标记）、DetectionService 协议、PixelAccess/ImageInput 像素抽象 |
| Quality | ImageQualityMetrics、QualityGate 纯判定、QualityGateConfig 阈值、NaiveImageMetrics 参考实现（校验算法数学正确） |
| Rules | PartExpectation、AssemblyRuleSet（版本化）、RuleEngineConfig、DefaultRuleEngine、QuantityCounter、RuleSetValidator |
| Demo | ScriptedScenario（8 场景）、ScriptedDemoDetectionService（固定种子确定性输出，isDemo=true） |
| Records | InspectionResult、版本化 JSON 信封（schemaVersion，前向兼容） |

## 5. 演示模式诚实性设计

- 演示器模型版本号固定 `demo-scripted-1.0.0`（`demo-` 前缀）
- `DetectionBatch.isDemo = true` 贯穿：结果页顶部橙色横幅、历史记录"演示"章、落库字段
- 演示器由**场景脚本**驱动，输出确定可重现（固定随机种子），本身有单测保证
- 规则引擎对演示与真实检测一视同仁——演示验证的是规则正确性，不是 AI 能力

## 6. 持久化约定（App 层）

- SwiftData 实体字段只用原始值（String/Data/Date/Int/Bool）；
  复杂结构（AssemblyRuleSet、InspectionResult）以 JSON Data 快照入库，
  历史页直接读快照渲染，schema 演进不破坏历史记录
- 图片存 `Application Support/Inspections/{id}.jpg`（JPEG 0.8）+ `Thumbnails/{id}.jpg`（最长边 400px）；
  DB 只存**相对路径**（iOS 重装后容器 UUID 变化，绝对路径必断）
- 关系必须声明 inverse；删除记录级联删除图片文件
- 检测完成才落库（显式 `context.save()`），中断不产生半截记录

## 7. 种子数据

- `App/Sources/Resources/SeedData/vehicles.json`（车型/零件）+ `rulesets/*.json`（规则集）
- JSON 格式由 Core 解码器定义与校验（Windows swift test 覆盖），首次启动幂等导入
- 规则集自带 `RuleEngineConfig` 阈值，保证"每条记录可追溯当时规则版本与阈值"

## 8. 模型版本管理（阶段一预留，阶段二启用）

- `MLModelInfoEntity` 为唯一事实源：name、version、sha256、bundleFileName、支持的车型列表
- 模型文件命名 `{name}-{version}.mlmodelc`；加载前校验 sha256，不符拒绝加载
- 规则集 PartID ↔ 模型类别表一致性由 `RuleSetValidator` 校验（Core，Windows 可测）
- 每条记录双版本（ruleSetVersion + modelVersion）；模型升级需在设置页显式激活

## 9. 错误处理约定

- Core 定义领域错误类型（如 `DetectionServiceError.modelUnavailable`）
- 问题文案用 `messageKey` 输出，App 层 L10n 映射中英双语文案
- 相机权限拒绝、模型未配置、规则集非法等均有用户可见的错误态与恢复路径

## 10. 阶段二 AI 识别架构（已实现，PILOT 试点模型已接入）

- `App/Sources/AI/`：`AIInferenceService` 协议（检测/细分类/特征提取/轮廓，
  不支持的能力默认抛 `capabilityUnsupported`）、`ModelRegistry`（SwiftData 登记快照 +
  Bundle Models/ 发现 + 标签文件契约校验）、`AIOutputParser`（NMS/softmax/embedding
  纯函数解析，NaN/Inf/负尺寸/越界类别/概率和异常一律 `invalidOutput`）、
  CoreMLDetector/Classifier/Embedding、VisionContourService（无需训练真实可用）、
  `AIAdapter`（AI 输出 → Core DetectionBatch，unknown 类透传给规则引擎承担拒识）、
  `AIInferenceSelfTest`（模型状态/测试图片/三段耗时）
- 检测流程真实分支：`InspectionFlowModel.runRealInference`（检测→逐实例裁剪细分类→适配→
  规则引擎），模型缺失/加载失败/契约不匹配均有双语文案 + 技术细节弹窗
- 模型契约（输入/归一化/标签/输出）全部冻结于 `Docs/ai-training-pipeline.md`，
  训练侧必须按此导出（含 labels.txt 标签文件与规则集一致性校验）
- 质量门与规则引擎**无需改动**——这正是识别/规则分离的收益
- 真实模型接入 = 把训练导出的 `.mlmodelc` 放入 `App/Sources/Resources/Models/`
  并登记 `MLModelInfoEntity`，其余零代码改动
- 试点状态（2026-12）：`part-detector` 0.1.0-pilot（YOLO11n，27 张试点图）+
  `part-classifier` 0.1.0-pilot（yolo11n-cls，相似件 111~222 top-K 候选），
  PILOT 车型闭环；模型自带 `Models/{name}-labels.txt` 为类别唯一事实源，
  检测器与分类器加载时均校验规则集覆盖。试点模型仅跑通流程，非生产质量

## 11. 轮廓比对模式（零训练真实算法）

- `App/Sources/Features/ReferenceMatch/`：Hu 不变矩（平移/旋转/缩放不变）+ Vision
  轮廓提取 + 标准样张库（`ReferenceSampleEntity`，样张照 + 轮廓点 JSON）
- `ContourSelector` 从 Vision 轮廓中筛出"零件整体轮廓"（点数/面积/居中三重过滤，
  纯函数可测）；相似度阈值按本实现实测标定（平移 0.91 / 缩放 0.78，栅格化混叠因素）
- 无需训练数据，适合样张先行的零件；与 Core ML 检测链路互不依赖

## 12. 采集模式（阶段三）

- `App/Sources/Features/Collection/`：批量拍摄 + 手动标签 + 导出 ZIP（图片 + CSV +
  manifest + SHA256 复核）+ 扫码按零件分文件夹（协议第 6 条）
- 导出数据即训练集输入（`prepare_dataset.py` → labelme 标注 → `train_yolo.py`）
