# PC 端训练 → Core ML 导出规范

本规范定义训练侧（Python + PyTorch）与 App 侧（Core ML + Vision）的**模型契约**。
App 端解析器（`AIOutputParser`）严格按本规范实现，输出不符即抛 `invalidOutput`，绝不猜测。

## 1. 总体流程

```
现场采集（阶段三 App 采集模式）
  → 标注（YOLO 格式 / COCO 格式，类别名 = PartID 字符串）
  → PC 训练（Python + PyTorch，推荐 ultralytics YOLO11 或自研）
  → 验证（留出集 mAP、未知类误报率 FAR）
  → 导出（coremltools ≥ 8.x，内置 NMS + palettization 量化）
  → 注册（MLModelInfoEntity：name/version/sha256/installedAt）
  → 自检（设置页"模型自检"跑测试图片）
  → 灰度发布 → 记录留痕（ruleSetVersion + modelVersion 双版本）
```

## 2. 模型清单与用途

| 模型名 | 任务 | 必需 | 说明 |
|---|---|---|---|
| part-detector | 多目标检测 | ✅ | 白车身/总装零件通用检测器 |
| part-classifier | 相似件细分类 | 推荐 | 对检测框裁剪图输出 top-K 型号候选 |
| part-embedding | 特征向量 + 检索 | 可选 | 512 维，相似件无训练样本时用检索兜底 |
| part-segmenter | 实例分割 | 可选 | 掩码用于视觉复核与面积统计 |
| hole-detector | 孔位/局部特征 | 可选 | 孔位数量与位置检测 |

轮廓/结构类局部特征不需要训练：App 用 Vision `VNDetectContoursRequest`（已实现）。

## 3. 输入与预处理规范（三套，App/训练侧共用契约）

**职责划分（固定）**：App 负责 resize（等比例填充到目标尺寸）+ 像素布局（RGB）；
**归一化全部由模型内预处理层执行**（coremltools 写入），App 不做数值归一化。

| 模型 | 输入名 | 尺寸 | 像素布局 | 归一化（模型内） |
|---|---|---|---|---|
| part-detector / part-segmenter | `image` | 640×640 | RGB | scale = 1/255，无 mean/std |
| part-classifier | `image` | 224×224 | RGB | mean=[0.485,0.456,0.406]、std=[0.229,0.224,0.225]（ImageNet 惯例） |
| part-embedding | `image` | 224×224 | RGB | 同分类（ImageNet 惯例） |

- 分类/特征输入来自 `ImageUtils.crop`：检测框（左上原点归一化）→ 裁剪 → 224×224（内部完成坐标原点换算）
- 预处理耗时（resize/裁剪/像素缓冲创建）与推理、后处理耗时分别计时，自检页三段展示

## 4. 输出规范（App 解析器契约）

> **契约总则**：App 解析器（`AIOutputParser`）严格按本节实现——形状不符、NaN/Inf、
> 负尺寸、越界类别、概率和异常一律抛 `invalidOutput`，**绝不猜测解析**。

### 检测：内置 NMS 输出（NMS 在模型内执行）

- **NMS 执行位置：模型内部**，App 不做 NMS。两条导出路径（均为文档化契约）：
  - **契约 v1**：ultralytics `export(format="coreml", nms=True)`——输出名 `coordinates`，形状 **[N, 7]**
  - **契约 v2（当前推荐）**：ultralytics `export(format="onnx", nms=True)` → coremltools 转换——
    输出名 `output0`，形状 **[N, 6]**（v2 原因：coremltools torch 前端存在 0-dim cast 缺陷，
    ONNX 前端稳定可靠；Windows 训练机导出 ONNX，macOS CI 转 Core ML）
- 输出名：`coordinates`（v1）或 `output0`（v2）；App 解析器按形状分派，绝不猜测
- 七字段契约（每行）：`[cx, cy, w, h, confidence, classIndex, 1]`

| # | 字段 | 含义 | 约束 |
|---|---|---|---|
| 0 | cx | 框中心 x | 归一化 [0,1]，**左上原点**（与 App BoundingBox 一致） |
| 1 | cy | 框中心 y | 同上 |
| 2 | w | 框宽 | 归一化 ≥ 0 |
| 3 | h | 框高 | 归一化 ≥ 0 |
| 4 | confidence | 置信度 | [0,1]，< 0.25 由解析器丢弃 |
| 5 | classIndex | 类别索引 | [0, C)，越界抛错 |
| 6 | NMS 占位 | 恒 1 | 保留位，不参与解析 |

- 解析器把 cx/cy/wh 转为左上原点 xywh 框（`AIAdapter` 再转 Core BoundingBox，越界钳制）

### 分类：softmax 概率
- 输出名：**`probs`**，形状 **[1, C]**，模型内已做 softmax
- 解析器校验：数值有限、概率和 ∈ [0.9, 1.1]；输出按置信度降序的候选（即"型号候选 top-K"）

### 特征：L2 归一化向量
- 输出名：**`embedding`**，形状 **[1, 512]**
- 解析器校验：数值有限、范数 > 0；做 L2 归一化；相似度 = 点积（cosine）
- 检索库：每零件标准照的 512 维向量（阶段三采集时生成，存 SQLite/JSON）

## 5. 类别标签规范

- **类别名 = PartID 字符串**（如 `BJ7-HINGE-L`），与规则集 `AssemblyRuleSet.expectations` 完全一致
- 追加保留类 **`unknown`**：训练时用"无关物体/背景框"作为 unknown 类正样本
- **标签文件契约**：模型随包附带 `Models/{name}-labels.txt`（每行一个类别名，顺序与
  classIndex 一致）。App 加载模型时以该文件为准，并校验**规则集全部零件均被覆盖**
  （缺失即报"模型类别表与规则集不一致"）——防止模型与规则集版本错位
- 拒识语义：unknown 类或低置信实例原样透传到规则引擎的外来件逻辑（wrongPart/extraPart），识别层不擅自丢弃

## 6. coremltools 导出示例（检测）

```python
import coremltools as ct
from coremltools.converters.mil import Builder as mb

# 以 ultralytics 为例（导出后按上表改造 I/O 亦可）
model = YOLO("runs/train/exp/weights/best.pt")
model.export(format="coreml", nms=True, imgsz=640, int8=True)
# 产物：part-detector.mlmodel → 编译
mlmodel = ct.models.MLModel("part-detector.mlmodel")
mlmodel.save("part-detector.mlmodel")
# Xcode 编译: xcrun coremlcompiler compile part-detector.mlmodel Models/
```

## 7. 质量门槛（进入 App 前必须达标）

| 指标 | 门槛 |
|---|---|
| 检测 mAP@0.5（留出集） | ≥ 0.85 |
| 细分类 top-1 准确率（相似件组内） | ≥ 0.95 |
| 未知类误报率（FAR） | ≤ 1% |
| 单帧推理（iPhone，ANE） | ≤ 200ms |

## 8. 训练与数据（阶段三落地）

- 数据采集：App"采集模式"已交付（`App/Sources/Features/Collection/`：批量拍摄 + 手动标签 + 导出 ZIP 含 CSV/manifest + 扫码按零件分文件夹），操作见 `Docs/data-collection-guide.md`
- 试点训练（2026-12，Windows GTX 1650）：27 张手持仪试点图（S1/S2 相似件对成对采集、G3 组、对比/新版）→ `part-detector`（YOLO11n，mAP50=0.94，训练集同源评估——**跑通流程用途，非生产质量**）；细分类试点 `part-classifier`（相似件 111~222 对）
- 数据量建议：每零件 ≥ 500 实例，覆盖光线/角度/遮挡变化；相似件组必须成对采集
- 数据增强：mosaic、HSV 扰动、旋转 ±15°、缩放 0.5–1.5
- 训练环境：CUDA GPU（≥ 8GB 显存），PyTorch 2.x，epoch 数按 mAP 收敛

## 9. 版本与留痕

- 模型文件名 `{name}-{version}.mlmodelc` 入 Bundle（Models/ 目录，文件夹引用）
- `MLModelInfoEntity` 登记 sha256；加载前校验（ModelRegistry）
- 每条检测记录保存 modelVersion + ruleSetVersion——历史可追溯
- 升级模型不自动切换规则集，设置页显式激活
