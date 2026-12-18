# iPhone 真机测试方法

当前开发机是 Windows、无 Mac——App 层编译由 GitHub Actions macOS runner 验证（CI 绿 = 编译通过），
**行为验收必须在真实 iPhone 上进行**。拿到 Mac 后按本文操作。

## 1. 前置条件

- Mac（Apple Silicon 或 Intel，macOS 26+，Xcode 26.4+）
- iPhone（iOS 17+，本 App 最低要求；推荐 iOS 18+ 机型）
- Apple ID（免费开发者账号即可跑真机调试，签名有效期 7 天）

## 2. 拉取与打开

```bash
git clone https://github.com/DanaYang1988/AutoCheckAI.git
cd AutoCheckAI
brew install xcodegen        # 如未安装
xcodegen generate            # 生成 AutoCheckAI.xcodeproj（.xcodeproj 不入库）
open AutoCheckAI.xcodeproj
```

## 3. 签名与运行

1. Xcode 打开工程 → 选中 `AutoCheckAI` target → **Signing & Capabilities**
2. 勾选 *Automatically manage signing*，Team 选你的 Apple ID
3. Bundle Identifier 改为你唯一的（如 `com.yourname.autocheck`，免费账号须修改默认值）
4. iPhone 用数据线连接 Mac，**设置 → 隐私与安全性 → 开发者模式** 打开（首次需要）
5. 顶部设备选择你的 iPhone → ⌘R 运行

## 4. 手动测试清单（逐项打勾）

### 4.1 采集模块（CameraService）

| # | 项目 | 操作与预期 |
|---|---|---|
| 1 | 实时预览 | 进入拍照页即出现实时画面，无明显卡顿 |
| 2 | 自动对焦/曝光 | 缓慢移动手机，画面持续保持对焦与亮度自适应 |
| 3 | 点击对焦 | 点画面任意位置：出现黄色对焦框（约 0.9 秒），该区域变清晰 |
| 4 | 原图/特写 | 点左下角按钮：1x ↔ 2x 切换，画面平滑缩放 |
| 5 | 快门拍照 | 拍完自动进入质量门/预览，无崩溃 |
| 6 | 分辨率门 | 正常拍摄通过；分辨率门在真机正常距离下不应触发（提示文案检查） |
| 7 | 质量门 | 拍纯色墙面 → 提示模糊/过曝；拍有纹理零件 → 通过 |
| 8 | 权限拒绝 | 设置里关掉相机权限 → 重进拍照页 → 显示权限引导文案 |
| 9 | 相册导入 | 模拟器：PhotosPicker 选图全流程可走通 |
| 10 | 拍摄提示条 | 画面下方显示距离/角度/光线三提示 |

### 4.2 检测链路

| # | 项目 | 操作与预期 |
|---|---|---|
| 11 | 8 演示场景 | 设置页切换场景，全流程走通，结果页裁决与判定矩阵一致 |
| 12 | Demo 标记 | 演示模式下：工作台横幅、结果页横幅、历史"演示"章齐全 |
| 13 | 历史详情 | 检测框叠加原图位置正确（竖拍尤其检查，EXIF 方向归一化） |
| 14 | 删除记录 | 历史详情删除后：列表消失、磁盘图片级联删除 |

## 5. 把结果反馈给开发

1. 每条失败项：**操作步骤 + 预期 + 实际现象**（截图/录屏最好）
2. 崩溃项：Xcode 控制台报错原文粘贴
3. 发回 Claude Code 会话（本仓库目录），开发会逐项修复后重新推送，重复第 2-4 节验证

## 6. 常见问题

| 问题 | 处理 |
|---|---|
| "Unable to install" 签名错误 | 改 Bundle ID 唯一；删除手机上的旧安装 |
| 开发者模式灰色 | 手机设置中开关一次，重连数据线 |
| 免费账号 7 天失效 | 重连 Mac 重新 ⌘R 即可续签 |
| 真机无"开始检测"响应 | 检查车型规则集是否导入（首次启动自动种子导入） |
