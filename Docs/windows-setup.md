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

## 日常验证（本机已验证可用，2026-12-17）

⚠️ 本机 VS 2022 BuildTools 实例注册不完整（`vswhere -latest` 查不到），Swift 驱动找不到 MSVC/SDK，直接 `swift test` 会报
`unable to load standard library for target 'x86_64-unknown-windows-msvc'`。**解决方案**：用批处理先建 VS 开发者环境再跑
（本机使用 VS 2026 BuildTools 的 MSVC 14.50）：

```bat
@echo off
call "C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvars64.bat" >nul
set "PATH=C:\Users\Yang Zhen\AppData\Local\Programs\Swift\Toolchains\6.4.4+Asserts\usr\bin;C:\Users\Yang Zhen\AppData\Local\Programs\Swift\Runtimes\6.4.4\usr\bin;%PATH%"
set "SDKROOT=C:\Users\Yang Zhen\AppData\Local\Programs\Swift\Platforms\6.4.4\Windows.platform\Developer\SDKs\Windows.sdk"
cd /d "C:\Users\Yang Zhen\AutoCheckAI\Packages\AutoCheckCore"
swift test
```

三个要点：① 工具链 bin 与 **Runtimes bin**（Foundation.dll 等运行时 DLL）都要进 PATH；② SDKROOT 指向工具链自带的 Windows.sdk；③ 新开终端（winget 安装后 PATH 已全局更新）后可直接 `swift test`，若仍报 stdlib 错误则用上面的 vcvars+SDKROOT 环境。

```bash
cd Packages/AutoCheckCore
swift build && swift test   # 106 个测试全部通过（2026-12-17 验证）
cd ../AutoCheckCLI
swift run AutoCheckCLI --ruleset Examples/bj7-v1.0.0.json --scenario missingPart
```

## 常见问题

| 问题 | 处理 |
|---|---|
| `swift: command not found` | 重启终端；检查 `C:\Users\<用户>\AppData\Local\Programs\Swift\Toolchains\<版本>\usr\bin` 是否在 PATH |
| 链接报 MSVC 相关错误 | VS Build Tools 的"使用 C++ 的桌面开发"工作负载未装全，重跑第 1 步 |
| 路径含空格报错 | 脚本里所有路径用引号包裹 |

## 兜底方案

若本机环境损坏，CI 的 `core-windows.yml`（windows-latest 自带 VS C++，自动装 Swift）会替本机跑同样的 `swift test`——推送代码即可获得验证结果。
