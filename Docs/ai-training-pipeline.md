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

## 3. 输入规范

### 检测 / 分割模型
- 输入名：**`image`**；尺寸 **640×640**；格式 RGB
- 归一化：**像素 ÷ 255**（scale=1/255，无 mean/std 偏移）——由 coremltools 写进模型预处理层，App 只负责尺寸与像素格式
- 图像布局：NHWC 或 NCHW 均可（coremltools 自动处理）

### 分类 / 特征模型
- 输入名：**`image`**；尺寸 **224×224**；RGB
- 归一化：**ImageNet 惯例** mean=[0.485,0.456,0.406]、std=[0.229,0.224,0.225]（coremltools 写入预处理）
- App 侧 `ImageUtils.crop` 输出裁剪图（含坐标原点换算）

## 4. 输出规范（App 解析器契约）

### 检测：内置 NMS 输出
- 输出名：**`coordinates`**，形状 **[N, 7]**（coremltools `nms` 构建）
- 每行 = `[cx, cy, w, h, confidence, classIndex, 1]`
  - cx/cy/w/h：**归一化 [0,1]，左上原点**（YOLO 约定，与 App 内 BoundingBox 一致）
  - 末位为 NMS 占位（恒 1）
- 置信度阈值 0.25（解析器默认；低于此值丢弃）

### 分类：softmax 概率
- 输出名：**`probs`**，形状 **[1, C]**，模型内已做 softmax
- 解析器输出按置信度降序的候选（即"型号候选 top-K"）

### 特征：L2 归一化向量
- 输出名：**`embedding`**，形状 **[1, 512]**
- 解析器做 L2 归一化；相似度 = 点积（cosine）
- 检索库：每零件标准照的 512 维向量（阶段三采集时生成，存 SQLite/JSON）

## 5. 类别标签规范

- **类别名 = PartID 字符串**（如 `BJ7-HINGE-L`），与规则集 `AssemblyRuleSet.expectations` 完全一致
- 追加保留类 **`unknown`**：训练时用"无关物体/背景框"作为 unknown 类正样本
- 拒识语义：unknown 类或低置信实例进入规则引擎的外来件逻辑（wrongPart/extraPart），识别层不擅自丢弃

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

- 数据采集：App 增加"采集模式"（连续拍摄 + 手动标签 + 导出）——待开发
- 数据量建议：每零件 ≥ 500 实例，覆盖光线/角度/遮挡变化；相似件组必须成对采集
- 数据增强：mosaic、HSV 扰动、旋转 ±15°、缩放 0.5–1.5
- 训练环境：CUDA GPU（≥ 8GB 显存），PyTorch 2.x，epoch 数按 mAP 收敛

## 9. 版本与留痕

- 模型文件名 `{name}-{version}.mlmodelc` 入 Bundle（Models/ 目录，文件夹引用）
- `MLModelInfoEntity` 登记 sha256；加载前校验（ModelRegistry）
- 每条检测记录保存 modelVersion + ruleSetVersion——历史可追溯
- 升级模型不自动切换规则集，设置页显式激活
