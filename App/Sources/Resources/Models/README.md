# Models 目录

本目录存放编译后的 Core ML 模型（`.mlmodelc`，**以文件夹引用整体打包**，目录结构不可打散）。

## 预期文件

| 文件 | 用途 | 状态 |
|---|---|---|
| `part-detector.mlmodelc` | 多目标零件检测（YOLO 系） | ❌ 未接入（无训练数据） |
| `part-classifier.mlmodelc` | 相似零件细分类 | ❌ 未接入 |
| `part-embedding.mlmodelc` | 零件特征向量（512 维，检索用） | ❌ 未接入 |
| `part-segmenter.mlmodelc` | 实例分割（可选能力） | ❌ 未接入 |
| `hole-detector.mlmodelc` | 局部特征-孔位检测（可选能力） | ❌ 未接入 |

**当前没有任何模型文件**：App 处于演示模式（设置页可关闭演示模式，但会明确提示"真实 AI 模型尚未接入"），不会把模拟识别伪装成真实 AI。

## 接入步骤（训练完成导出后）

1. 按 `Docs/ai-training-pipeline.md` 训练并导出 `.mlmodelc`
2. 复制到本目录（文件名与上表一致）
3. 更新 `SeedData` 或设置页的模型登记（`MLModelInfoEntity`：name/version/sha256/installedAt）
4. 在 设置 → 模型版本 确认"已安装"，运行"模型自检"

## 测试图片

自检使用的测试图片放在 `SeedData/TestImages/*.jpg`（当前未配置——诚实起见不内置伪造图片）。
