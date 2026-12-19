# 内置演示视频生成

`make_demo_video.py` 生成 App 内置的演示视频（`App/Sources/Resources/Videos/demo-video.mp4`），
登录页与设置页可播放（`App/Sources/Features/DemoVideo/DemoVideoView.swift`）。

## 规格

- 720×1280（9:16 竖屏）、30fps、54 秒、12 分镜
- 编码：mp4v（MPEG-4 Part 2，opencv 内置编码器，无外部依赖，iOS AVPlayer 可播放）
- 画面与 App 同主题（AppTheme 深蓝工业风），全程橙色"演示"标识，
  片尾如实声明：检测结果为演示脚本生成，规则引擎为真实实现
- 分镜覆盖：片头 / 登录 / 工作台 / 车型（PILOT 试点标注）/ 拍摄 / 检测中 /
  结果页（演示横幅+检测框）/ 扫码（二维码+条形码）/ 轮廓比对 / 模型自检 / 历史 / 片尾声明

## 重新生成

```bat
cd autocheck-training
venv\Scripts\python ..\AutoCheckAI\tools\demo-video\make_demo_video.py
```

依赖：PIL + opencv-python（训练 venv 已含）。生成后把 mp4 提交到仓库（App 打包需要）。
改分镜：编辑脚本 `SCENES` 列表与对应 `scene_*` 函数，重跑脚本。
