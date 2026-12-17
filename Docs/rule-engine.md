# 装配规则引擎判定矩阵

`DefaultRuleEngine.evaluate(batch:ruleSet:config:)` 是纯函数，本项目正确性的核心。
执行顺序固定：置信度分带 → 匹配（zone 过滤）→ 数量统计 → 逐项判定 → 聚合裁决。

## 1. 置信度分带（映射"需要复核"）

| 置信度 c | 状态 | 影响 |
|---|---|---|
| c ≥ okConfidenceThreshold（默认 0.85） | 可信 | 可参与自动 OK |
| reviewThreshold ≤ c < okThreshold（0.60–0.85） | 低置信 | 关联结论强制 review，附 lowConfidence 问题 |
| c < reviewThreshold（0.60） | 不可信 | 不计入有效检测；产生 lowConfidence/notDetected |

**硬保证**：任何 `lowConfidence` 问题存在时，最终裁决封顶为 review（即使其他项全过）——由聚合函数实现，不依赖各分支自觉。

## 2. 匹配阶段（每个 expectation 独立）

1. 期望件有 zone 时按 `ZoneMatchMode` 判断检测框是否落在期望区域内：
   - `containment`（默认）：检测框**中心点**落在 zone 内。小零件装在大区域内时 IoU 必然偏小，故不用 IoU 做默认
   - `centerDistance`：检测框中心距 zone 中心 ≤ zoneCenterTolerance（默认 0.10）
   - `iou`：IoU ≥ zoneIoUMinimum（默认 0.30，适合区域与零件尺寸相近的紧凑场景）
2. 分类：`primary`（partID 匹配且可信）/ `similarHits`（top-1 ∈ 相似件清单）/ 外来件（不属于任何期望件与相似清单）
3. `QuantityCounter` 独立统计可信数/可疑数/不可信数/遮挡数

## 3. 判定矩阵

| 情形 | 判定 | 裁决 |
|---|---|---|
| 期望件数量齐全且全部可信 | 通过 | OK |
| 期望件 0 个，**锚点件**成立 | missing 漏装 | NG |
| 期望件 0 个，锚点不成立 | notDetected 未检测到 | 复核 |
| 期望件被遮挡标记 | occluded 被遮挡 | 复核 |
| 0 < 实检数 < 期望数 | insufficientCount 少装 | NG |
| 实检数 > 期望数 | excessCount 多装 | NG |
| zone 内出现非期望件（可信） | wrongPart 错装 | NG |
| zone 内出现非期望件（低置信） | wrongPart（warning） | 复核 |
| top-1 命中相似件清单 | similarPart 疑似相似件 | **复核（永不自动 NG）** |
| 非期望件出现在画面全局（可信/低置信） | extraPart 多装异物 | NG / 复核 |
| 位置偏移轻微 | positionDeviation | 复核 |
| 位置完全出 zone（严重偏移） | positionDeviation | NG |
| 方向偏差超容差 / isFlipped 不符 | orientationError 装反 | NG |
| 要求查方向但模型未输出 orientation | 方向信息缺失 | 复核 |
| 质量门失败（未跑检测，记录仍落库） | imageQualityPoor | 复核 |

**锚点件定义**：同 zone（或全局，当期望件无 zone 时）内存在**其他**期望件的高置信检测，
证明"画面拍到了、能看清"，此时该件不存在才能判定为真正漏装；否则诚实输出"未检测到"。

**遮挡处理**：`occlusion == .occluded` 的检测不参与缺失判定（既不算有也不算没有），单独产生 occluded 问题要求复核。

**相似件处理**：相似件语义是"疑似错装"，需要人眼确认，所以永远只给复核、不给自动 NG。

## 4. 聚合裁决

```
verdict = 存在 severity == .error 的问题 → ng
       否则 存在 warning 问题          → review
       否则                           → ok
（叠加第 1 节封顶：存在 lowConfidence → 至少 review）
```

## 5. 阈值配置（RuleEngineConfig）

随规则集 JSON 一起分发与留痕：okConfidenceThreshold / reviewConfidenceThreshold /
zoneIoUMinimum / zoneCenterTolerance / anchorConfidenceForAbsence。
初始默认值需真机标定（见 Docs/device-verification-checklist.md）。
