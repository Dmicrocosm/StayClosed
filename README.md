<div align="right"><a href="README.en.md">English</a> · <a href="INTRODUCTION.md">中英双语简介</a> · <a href="docs/releases/v0.1.0.md">v0.1.0 发布说明</a></div>

<img src="assets/logo.svg" width="112" align="right" alt="StayClosed logo" />

# StayClosed（防后台）

**Launch clean. Exit clean.**  
让指定软件**不自启**，退出后**不留后台**。

![platform](https://img.shields.io/badge/platform-Windows%2010%2F11-0078D6)
![powershell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE)
![license](https://img.shields.io/badge/license-MIT-green)
![version](https://img.shields.io/badge/version-0.1.0-blue)
[![ci](https://github.com/Dmicrocosm/StayClosed/actions/workflows/ci.yml/badge.svg)](https://github.com/Dmicrocosm/StayClosed/actions/workflows/ci.yml)

StayClosed 是一个 Windows 优先、配置驱动的开源小工具。它不试图“优化”整个系统，只做两件具体的事：

1. **关掉指定软件的自启**：按配置的规则，停用该软件的登录启动任务/启动项、计划任务、服务（MSIX 打包服务通过注册表 `Start` 处理）。
2. **退出即清净**：用 StayClosed 生成的快捷方式启动软件；等它**真正退出**后，停止配置的服务并结束配置的残留进程，然后隐藏的 watcher 自动退出。

> 项目来自一个真实问题：**Claude Desktop 的 `CoworkVMService`**。Claude 点窗口 X 只会隐藏到托盘；真正退出后 `claude.exe` 都结束了，`cowork-svc.exe` 却继续驻留。每次 Claude 更新还会把服务重新注册为自动启动。StayClosed 把这套处理抽象成可复用的 profile 引擎。详见 [Claude Desktop 案例](docs/CLAUDE-CASE-STUDY.md)。

> ⚠️ 使用前请先读 [安全说明](docs/SAFETY.md)。StayClosed 会按你的配置修改注册表、计划任务、服务、启动项，并结束匹配的进程；请先 `-DryRun`，并确认 profile 内容。

## 特性

- **配置档案（profile）驱动**：每个软件一个 JSON；明确写出要关哪些自启项、退出后要清什么。没有隐式猜测。
- **自启规则**：`registry-run`、`startup-folder`、`scheduled-task`、`service`、`appx-startup-task` 五类；支持 `-DryRun`、自动备份、`restore`。
- **退出清理**：`launch` 启动并监视目标；应用真正退出后经过静默期，再停止服务、结束残留进程；支持 `cleanup` 立即清理。
- **快捷方式生成**：`shortcut` 生成桌面/开始菜单启动器；可同时生成 cleanup-only 快捷方式。
- **只读发现**：`discover -Hint <text>` 扫描 Run/RunOnce、启动文件夹、计划任务、服务与 MSIX/ApX 启动任务，给出可直接粘贴的规则建议。
- **工具本身不常驻**：没有后台服务、没有驱动、没有遥测。只有 `launch` 在目标软件打开期间运行一个隐藏的 PowerShell watcher；软件退出并清理后 watcher 退出。
- **安全默认**：默认把服务设为 `Manual (Start=3)` 而不是 `Disabled (Start=4)`；对 Claude 这类应用，`Start=4` 可能导致主程序打不开。清理时默认排除启动前已存在的进程，避免误杀独立 CLI。
- **可审计**：纯 PowerShell + JSON，无外部依赖；日志、备份和恢复都是普通文件。

## 它不做什么

- 不是防火墙、不是内核级拦截器，也不会阻止软件被其他程序/服务/更新器重新拉起。
- 不删除聊天、会话、配置、缓存等用户数据。
- 不自动发现并生成完整 profile（`discover` 只给候选规则；需要你确认/整理）。
- v0.1 没有自动“更新后再改回来”的守护任务；软件更新若重置了自启项，请重新 `apply`。带事件触发的 guard 任务在 [路线图](docs/ROADMAP.md) 中。
- 目前仅支持 Windows 10/11 + PowerShell 5.1+；没有 GUI，也没有 macOS/Linux 实现。

## 要求

- Windows 10 / 11
- PowerShell 5.1+（Windows 自带）
- 普通权限即可使用：`list`、`discover`、`status`、`launch`、`cleanup`、`shortcut`、用户级 Run / 用户启动文件夹 / AppX 启动任务规则。
- **管理员权限**：涉及 `HKLM` Run、公共启动文件夹、计划任务、服务（含 `CoworkVMService` 这类 MSIX 打包服务）的规则。请从“以管理员身份运行”的 PowerShell 执行 `apply` / `restore`。`-DryRun` 不需要管理员。

## 快速开始

```powershell
# 克隆仓库并进入目录
git clone https://github.com/Dmicrocosm/StayClosed.git
cd StayClosed

# 如果脚本被策略阻止，用 powershell -ExecutionPolicy Bypass -File ... 形式
.\stayclosed.ps1 help
.\stayclosed.ps1 list
.\stayclosed.ps1 doctor

# 看看 Claude 的自启候选（只读）
.\stayclosed.ps1 discover -Hint Claude

# 查看 Claude 预设当前状态
.\stayclosed.ps1 status claude-desktop

# 先预演再执行
.\stayclosed.ps1 apply claude-desktop -DryRun
# 管理员 PowerShell 中执行：
.\stayclosed.ps1 apply claude-desktop

# 生成启动快捷方式（默认桌面）
.\stayclosed.ps1 shortcut claude-desktop -Destination Desktop

# 之后用快捷方式打开 Claude；结束时用托盘“退出”或 文件 → 退出
# 如果 Claude 是在别处打开的，或想立即清理：
.\stayclosed.ps1 cleanup claude-desktop

# 还原最近一次 apply 的改动
.\stayclosed.ps1 restore claude-desktop
```

> 如果 PowerShell 提示“禁止运行脚本”，可以用：
> `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\stayclosed.ps1 <command> ...`

### Claude Desktop 示例（2026-12 实测）

`presets/claude-desktop.json` 做的事情：

- 关闭 Claude 应用自启任务 `ClaudeStartup`（HKCU AppX `State=0`）；
- 把 `CoworkVMService` 的 `Start` 从 `2` 改为 `3`（Manual）——**不是 `4`**；
- `launch`：通过 AppX 启动 Claude；等所有 `claude.exe` 退出并静默 10 秒后停止 `CoworkVMService`、清理 Claude 包内残留与 Claude Chrome native host；
- 实测：Claude `18.35363.2.0 → 19.39161.4.0` 自动更新会重注册服务并把它改回自动启动；本机另有个人守护任务把 `Start` 改回 3。v0.1 的 `apply` 可以手动重新应用；自动守护见路线图。
- StayClosed 本体的真实端到端实测（2026-12-19，Claude 19.39161.4.0）：`launch claude-desktop` 启动 → 检测到 Claude 进程（峰值 11 个）→ `文件 → 退出` → 10 秒静默 → 自动停止 `CoworkVMService`、清理残留并退出 watcher；结束后服务 `Stopped / Manual`、`Start=3`、无 Claude 进程。
- 关键行为：**点窗口 X 只是隐藏到托盘，不是退出**。必须用托盘菜单“退出”或 `文件 → 退出`，`launch` 才进入清理。若只想立即清理：`cleanup claude-desktop`（Claude 还在运行时默认拒绝，需先退出或 `-Force`）。

## 工作方式

```
profile.json
   ├─ app      : 如何识别目标应用进程（名称 + 路径/命令行）
   ├─ launch   : 如何启动（AppX 或可执行文件路径）
   ├─ autostart: 列出要关闭的自启项（5 类规则）
   ├─ cleanup  : 退出后要 stop 的服务 + 要结束的残留进程
   └─ shortcut : 可选图标与描述

apply   : 读取 autostart → 检查当前值 → 备份 → 修改（需管理员时）
launch  : 启动/挂接应用 → 等待进程清零并静默 → 停服务 + 清进程 → 退出 watcher
cleanup : 立即执行 cleanup 部分（默认拒绝在应用仍运行时清理）
restore : 按最近备份逐项还原，并把备份标记为 restored
discover: 只读扫描系统自启位置，输出候选与建议规则
```

更完整的 schema、每类规则字段、匹配语义与示例见 **[docs/PROFILES.md](docs/PROFILES.md)**；架构与设计取舍见 **[docs/DESIGN.md](docs/DESIGN.md)**；安全模型见 **[docs/SAFETY.md](docs/SAFETY.md)**。

## 项目结构

```
StayClosed/
├─ stayclosed.ps1              # CLI 入口
├─ src/StayClosed/             # PowerShell 模块（StayClosed.psd1/.psm1 + Private/Public）
├─ presets/                    # 维护并测试过的预设（claude-desktop）
├─ profiles/                   # 用户/贡献者创建的 profile（example-profile.json 为模板）
├─ docs/                       # 配置、设计、安全、案例、路线图
├─ tests/                      # Pester 5 测试
├─ assets/                     # logo 等
└─ .github/                    # CI、issue/PR 模板
```

## 测试

需要 Pester 5（CI 会安装）：

```powershell
# 本地如果有 Pester 5：
Import-Module Pester
Invoke-Pester -Path .\tests\StayClosed.Tests.ps1 -Output Detailed
```

当前测试覆盖：模块与 profile 校验、进程匹配（名称/路径/命令行/基线排除）、HKCU Run 值 apply/restore（保留 `ExpandString` 类型）、用户启动文件夹 apply/restore、AppX 启动任务 apply/restore、缺失规则的安全跳过、启动→等待退出→清理（用系统 `ping.exe` 作为无窗口测试程序）、快捷方式生成（含 `-Icon path,index`）、CLI smoke。共 21 个测试，全部通过（2026-12-19，Windows 11 / PowerShell 5.1 / Pester 5.7.1）。

## 路线图

- **更新后自动守护**：定时/事件触发（如 SCM 7045）的 SYSTEM 任务，在软件更新重置自启项后自动重新 apply。
- 更丰富的预设与 `discover` 自动生成 draft profile。
- `-Json` 输出、批量 profile、日志轮转。
- 可选的托盘/GUI 配置器（不常驻）与安装包（Scoop/winget/MSI）。
- macOS launchd / Linux systemd 后端（设计上保留扩展空间）。

完整说明见 [docs/ROADMAP.md](docs/ROADMAP.md)。

## 贡献

欢迎提交新预设、profile 规则、文档和 bug 修复。请先读 [CONTRIBUTING.md](CONTRIBUTING.md) 和 [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)。安全问题请按 [SECURITY.md](SECURITY.md) 私下报告，不要直接开公开 issue。

## 许可

[MIT](LICENSE) © 2026 StayClosed contributors

> StayClosed 是独立开源项目，与 Anthropic 或其他被管理的软件厂商无关；文中出现的产品名称仅用于说明兼容/测试对象。请只在你拥有或获授权管理的设备上使用。
