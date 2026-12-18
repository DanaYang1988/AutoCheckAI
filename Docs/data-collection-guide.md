# 阶段三 B：真实数据试点采集指南

> 本文档面向现场采集与 PC 侧数据接收。App 端导出功能已就绪
> （批次/零件/类型筛选 + CSV/Manifest/ZIP + 完整性复核），
> 本文定义**采集组织规则**与**Windows 侧校验方法**。
> 暂不启动模型训练。

## 1. physical_sample_id 分组规则

**规则：`{车型代号}-{零件简称}-{三位序号}`，序号终身不复用。**

| 项 | 说明 | 示例 |
|---|---|---|
| 前缀 | 车型代号 | `BJ7` |
| 零件简称 | 与 PartID 尾缀一致（便于对照） | `HINGEL` / `HINGER` / `CLIP` / `SENSOR` |
| 序号 | 3 位，从 001 递增；**删除后不复用** | `001` |

示例：`BJ7-HINGEL-001`（BJ7 前门左铰链第 1 个实物样本）。

要点：
- **同一个实物样本**在不同视角/光照下的所有照片，必须使用**同一个** sample_id
- 同一零件不同实物 → 不同序号（即使外观完全相同）
- 采集页支持点选已有编号（App 会提示该零件已登记的样本），避免编号混乱
- 序号分配建议：同一零件先连续采集完一个样本再换下一个

## 2. 首批 100 张采集记录表（模板）

**采集对象：T15 车身铝型件**（协议零件，见 Docs/protocol-requirements.md 与
SeedData/vehicles.json）。计划分布：**12 种零件 × 2 个实物样本 × 4 个视角 ≈ 96 张，
另加相似件对补充 ≥4 张 → 共 100 张**；光照以室内 LED 为主、室外补充。

| 序号 | 日期 | 批次ID | 零件 (part_id) | 样本编号 (physical_sample_id) | 视角 | 光照 | 质量 | 划分 |
|---|---|---|---|---|---|---|---|---|
| 001 | | B-… | T15-8400020 | T15-RAIL-001 | front | indoorLED | ☐ | train |
| 002 | | B-… | T15-8400020 | T15-RAIL-001 | back | indoorLED | ☐ | train |
| 003 | | B-… | T15-8400020 | T15-RAIL-001 | left | indoorLED | ☐ | train |
| 004 | | B-… | T15-8400020 | T15-RAIL-001 | oblique | indoorLED | ☐ | train |
| 005 | | B-… | T15-8400020 | T15-RAIL-002 | front | indoorLED | ☐ | train |
| … | | | | （同零件 002 样本循环 4 视角） | | | | |
| 045 | | B-… | **501003687AA**（相似件） | T15-RAIL-S-001 | front/back | indoorLED | ☐ | train |
| 046 | | B-… | 501003687AA | T15-RAIL-S-001 | left/oblique | indoorLED | ☐ | train |
| … | | | | （其余 11 种零件 × 2 样本 × 4 视角，三对相似件各补 2 张） | | | | |
| 097 | | B-… | T15-5400P02AA | T15-APILLAR-003 | oblique | outdoorSun | ☐ | test |
| … | | | | | | | | |
| 100 | | B-… | T17-5400P02AA（相似件） | T15-APILLAR-S-001 | front | outdoorCloud | ☐ | test |

**样本编号规则**（与第 1 节一致）：`{车型}-{零件简称}-{三位序号}`；相似件样本加 `-S` 后缀区分
（如 `T15-RAIL-S-001`），保证采集/划分/检索全程可区分相似对。

**操作流程（每张）**：
1. 首页 → 数据采集 → 新建批次（名称如"T15-试点-第一批"，车型选 **T15**）
2. 进入批次 → 选零件（12 种 + 3 相似件均在列表）→ 输入/点选样本编号 → 选视角 → 选光照
3. 拍摄 → 观察即时质量横幅：不合格（模糊/过暗/过曝）**立即重拍**（不合格图默认不进正式集）
4. 每样本拍完 4 视角再换下一个实物；**相似件对必须成对采集且同一天拍摄**（光照一致性）

## 3. 数据集划分规范（防实物样本泄漏）

**核心原则：划分单位是 physical_sample_id，不是图片。同一个实物样本的所有照片必须全部进入同一划分（train 或 test）。**

| 规则 | 说明 |
|---|---|
| 划分粒度 | 按实物样本（physical_sample_id）整体划分 |
| 建议比例 | 每零件 3 样本 → 2 训练 + 1 测试（2:1）；样本更多时按 80/20 |
| 试点期操作 | 在记录表"划分"列人工标注；导出时按样本编号范围分批导出（如 `BJ7-*-001/002` → train，`*-003` → test） |
| **泄漏检查（强制）** | Windows 侧校验时执行：train 与 test 两个 manifest 的 physical_sample_id **交集必须为空**（脚本见第 5 节） |
| 补充规则 | 相似件对（HINGE-L/HINGE-R）应成对进入同一划分——测试集才能覆盖"相似件区分"场景 |

## 4. 真实照片与 Demo 数据隔离规则

| 层 | 规则 |
|---|---|
| App 类型层 | 采集实体（CaptureImageEntity）与检测记录（InspectionRecordEntity）完全独立；采集模块不经过演示检测器 |
| 来源标识 | 每张采集图记录 source：`device`（相机直采）/ `imported`（相册导入）；**没有任何 demo 来源路径** |
| 导入确认 | imported 来源须用户在拍摄页明确勾选"确认为真实现场照片"方可进入正式集；来源记录始终保留 imported，不伪装成直采 |
| 导出层防线 | 导出白名单仅 `{device, imported}`，其他任何来源值（含未来可能的 demo）一律拒绝 |
| 正式训练集 | 三条件缺一不可：质量 pass + 来源合规（device 或 imported+confirmed）+ 非重复 |
| 检测演示数据 | 检测页演示模式产生的记录带 `isDemo=true` 与"演示"章，与采集数据物理隔离（不同实体、不同存储目录） |
| Windows 侧复核 | 校验 manifest 每条目 `sourceRaw ∈ {device, imported}` 且 imported 必须 `sourceConfirmed=true` |

## 5. Windows 接收 ZIP 后的数据校验方法

### 5.1 解压

```powershell
# 7-Zip 或资源管理器解压 dataset.zip，得到：
#   images/{image_id}.jpg
#   metadata.csv
#   manifest.json
```

### 5.2 逐文件校验脚本（PowerShell 7 或 5.1）

将以下内容保存为 `verify-dataset.ps1`，在解压目录下运行：

```powershell
param([string]$Dir = ".")

$manifestPath = Join-Path $Dir "manifest.json"
if (-not (Test-Path $manifestPath)) { throw "manifest.json 缺失" }

$manifest = Get-Content $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
$entries = $manifest.entries

$failed = 0
$total = $entries.Count
$sha256 = [System.Security.Cryptography.SHA256]::Create()

foreach ($entry in $entries) {
    $path = Join-Path $Dir $entry.relativePath
    if (-not (Test-Path $path)) {
        Write-Host "缺失: $($entry.relativePath)"; $failed++; continue
    }
    $size = (Get-Item $path).Length
    if ($size -ne $entry.fileSizeBytes) {
        Write-Host "大小不匹配: $($entry.relativePath)"; $failed++; continue
    }
    $hash = ([System.BitConverter]::ToString($sha256.ComputeHash([System.IO.File]::ReadAllBytes($path)))).Replace("-","").ToLower()
    if ($hash -ne $entry.sha256Hex) {
        Write-Host "SHA-256 不匹配: $($entry.relativePath)"; $failed++; continue
    }
    # 来源与质量规则（正式训练集）
    if ($manifest.kind -eq "training") {
        if ($entry.sourceRaw -ne "device" -and -not ($entry.sourceRaw -eq "imported" -and $entry.sourceConfirmed)) {
            Write-Host "来源不合规: $($entry.relativePath) source=$($entry.sourceRaw)"; $failed++
        }
        if ($entry.qualityRaw -ne "pass") { Write-Host "质量不合格混入: $($entry.relativePath)"; $failed++ }
        if ($entry.isDuplicate) { Write-Host "重复图片混入: $($entry.relativePath)"; $failed++ }
    }
}
Write-Host "校验完成: $total 条, 失败 $failed 条"
if ($failed -gt 0) { exit 1 }
```

### 5.3 CSV 行数校验

```powershell
$csv = Import-Csv (Join-Path $Dir "metadata.csv") -Encoding UTF8
# 必需字段完整性
$required = @("image_id","part_id","physical_sample_id","vehicle_model","view_angle","lighting_condition","capture_batch","captured_at","image_path","image_quality_status")
$missing = $required | Where-Object { $_ -notin $csv[0].PSObject.Properties.Name }
if ($missing) { Write-Host "CSV 缺字段: $($missing -join ',')"; exit 1 }
if ($csv.Count -ne $total) { Write-Host "CSV 行数 $($csv.Count) 与图片数 $total 不一致"; exit 1 }
Write-Host "CSV 校验通过: $($csv.Count) 行, 字段完整"
```

### 5.4 训练/测试样本泄漏检查（两批导出对比）

```powershell
param([string]$TrainDir, [string]$TestDir)
$train = (Import-Csv (Join-Path $TrainDir "metadata.csv") -Encoding UTF8).physical_sample_id | Sort-Object -Unique
$test  = (Import-Csv (Join-Path $TestDir  "metadata.csv") -Encoding UTF8).physical_sample_id | Sort-Object -Unique
$leak = $train | Where-Object { $_ -in $test }
if ($leak) { Write-Host "样本泄漏: $($leak -join ',')"; exit 1 }
Write-Host "样本划分无泄漏: train $($train.Count) 样本 / test $($test.Count) 样本"
```

### 5.5 校验通过判据

- 5.2 脚本失败数 = 0（存在性/大小/SHA-256/来源/质量全过）
- 5.3 CSV 字段完整且行数一致
- 5.4 train/test 样本交集为空
- 全部通过后数据集才可用于训练（阶段三 C）
