# Windows 开发环境搭建（Swift 工具链）

本仓库主开发机为 Windows：Core 逻辑（`Packages/AutoCheckCore`）在本机编译与单测，
iOS App 层编译由 GitHub Actions macOS runner 完成。

## 安装步骤（2026-12-17 在本机实际执行的命令）

```powershell
# 1. VS 2022 Build Tools（C++ 工作负载，Swift 编译链接依赖 MSVC；约 3-6 GB）
winget install --id Microsoft.VisualStudio.2022.BuildTools `
  --override "--quiet --wait --norestart --nocache --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended" `
  --accept-source-agreements --accept-package-agreements

# 2. Swift 工具链
winget install --id Swift.Toolchain --accept-source-agreements --accept-package-agreements

# 3. GitHub CLI（推送仓库、CI 触发）
winget install --id GitHub.cli --accept-source-agreements --accept-package-agreements
```

安装过程会弹 UAC 管理员确认框，需要点"是"。装完重启终端（刷新 PATH）。

## 日常验证

```bash
cd Packages/AutoCheckCore
swift build
swift test
```

## 常见问题

| 问题 | 处理 |
|---|---|
| `swift: command not found` | 重启终端；检查 `C:\Users\<用户>\AppData\Local\Programs\Swift\Toolchains\<版本>\usr\bin` 是否在 PATH |
| 链接报 MSVC 相关错误 | VS Build Tools 的"使用 C++ 的桌面开发"工作负载未装全，重跑第 1 步 |
| 路径含空格报错 | 脚本里所有路径用引号包裹 |

## 兜底方案

若本机环境损坏，CI 的 `core-windows.yml`（windows-latest 自带 VS C++，自动装 Swift）会替本机跑同样的 `swift test`——推送代码即可获得验证结果。
