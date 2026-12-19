# Models 目录

本目录存放编译后的 Core ML 模型（`.mlmodelc`，**以文件夹引用整体打包**，目录结构不可打散）。

## 预期文件

| 文件 | 用途 | 状态 |
|---|---|---|
| `part-detector.mlmodelc` | 多目标零件检测（YOLO11n） | ✅ **已接入（试点版 0.1.0-pilot，类别 111/222/333/unknown）** |
| `part-classifier.mlmodelc` | 相似零件细分类（yolo11n-cls，softmax [1,4]，输出名 probs，模型内 ImageNet 归一化） | ✅ **已接入（试点版 0.1.0-pilot，类别 111/222/333/unknown，留出集 top1=0.889）** |
| `part-embedding.mlmodelc` | 零件特征向量（512 维，检索用） | ❌ 未接入 |
| `part-segmenter.mlmodelc` | 实例分割（可选能力） | ❌ 未接入 |
| `hole-detector.mlmodelc` | 局部特征-孔位检测（可选能力） | ❌ 未接入 |

**试点模型已接入**：`part-detector` 为 27 张全图框试点数据训练的 YOLO11n
（mAP50≈0.94，验证训练→导出→编译→接入全链路）；`part-classifier` 为同批数据
训练的 yolo11n-cls（unknown 类为合成背景占位，留出集 top1=0.889）。均为
**跑通流程用途的试点模型，非生产质量**。适用于 **PILOT 车型**
（零件 111/222/333），其他车型在真实模型训练完成前保持演示模式。

## 接入步骤（训练完成导出后）

1. 按 `Docs/ai-training-pipeline.md` 训练并导出 `.mlmodelc`
2. 复制到本目录（文件名与上表一致）
3. 更新 `SeedData` 或设置页的模型登记（`MLModelInfoEntity`：name/version/sha256/installedAt）
4. 在 设置 → 模型版本 确认"已安装"，运行"模型自检"

## 测试图片

自检使用的测试图片放在 `SeedData/TestImages/*.jpg`（当前未配置——诚实起见不内置伪造图片）。
