# StayClosed — 项目简介 / Project Introduction

[![ci](https://github.com/Dmicrocosm/StayClosed/actions/workflows/ci.yml/badge.svg)](https://github.com/Dmicrocosm/StayClosed/actions/workflows/ci.yml)

[中文](#中文) | [English](#english) | [v0.1.0 Release Notes](docs/releases/v0.1.0.md)

---

## 中文

**StayClosed（防后台）** 是一个面向 Windows 的开源命令行工具：按显式配置让指定软件不在登录时自动启动，并在用户真正退出该软件后停止相关服务、清理残留的后台进程。

它不常驻后台、不安装驱动、不发送遥测。每个软件由一份 JSON **profile（配置档案）** 描述；`launch` 只会在目标应用打开期间运行一个隐藏的 PowerShell watcher，清理结束后 watcher 自行退出。

- **仓库**：<https://github.com/Dmicrocosm/StayClosed>
- **许可证**：[MIT](LICENSE)
- **版本**：v0.1.0（2026-12-19）
- **要求**：Windows 10 / 11，PowerShell 5.1+

### 为什么做

很多桌面软件会在两个地方“留一手”：登录时自启；窗口关了或退出了，后台服务/辅助进程还在跑。

典型例子是 Claude Desktop：点窗口 X 只是隐藏到托盘；真正退出后 `claude.exe` 都结束了，`CoworkVMService`（`cowork-svc.exe`）却继续驻留。Claude 更新还会把服务重新注册为自动启动；而直接把服务设为 `Disabled (Start=4)` 又可能让 Claude 打不开。

StayClosed 从这次实际修复中抽象而来，把处理逻辑泛化成可复用的 profile 引擎。详见 [Claude Desktop 案例研究](docs/CLAUDE-CASE-STUDY.md)。

### 核心能力

- **五类自启规则**：`registry-run`、`startup-folder`、`scheduled-task`、`service`（SCM 或 MSIX 打包服务的注册表 `Start`）、`appx-startup-task`。
- **安全地修改**：`apply -DryRun` 预演；实际 `apply` 前自动备份；`restore` 可还原最近一次改动；机器级规则需要管理员，用户级规则不需要。
- **退出清理**：`launch` 启动并监视应用；等所有目标进程真正退出并经过静默期（默认 10 秒），停止配置的服务、结束配置的残留进程，然后 watcher 退出。
- **快捷方式**：`shortcut` 生成桌面/开始菜单启动器；也可以生成 cleanup-only 快捷方式。默认使用安全启动方式，不需要常驻托盘程序。
- **只读发现**：`discover -Hint <text>` 扫描 Run/RunOnce、启动文件夹、计划任务、服务和 AppX 启动任务，输出可直接粘贴的规则建议。
- **安全默认**：服务默认 `Manual (3)`，不是 `Disabled (4)`；清理排除启动前已存在的进程（避免误杀独立 CLI）；`cleanup` 在目标应用仍在运行时拒绝执行（除非 `-Force`）。
- **可审计**：纯 PowerShell + JSON，无运行时第三方依赖；日志、备份都是普通文件，默认位于 `%LOCALAPPDATA%\StayClosed`。

### 快速开始

```powershell
git clone https://github.com/Dmicrocosm/StayClosed.git
cd StayClosed

.\stayclosed.ps1 list
.\stayclosed.ps1 status claude-desktop
.\stayclosed.ps1 apply claude-desktop -DryRun

# 以下 apply 需要管理员权限：请从“以管理员身份运行”的 PowerShell 执行
.\stayclosed.ps1 apply claude-desktop
.\stayclosed.ps1 shortcut claude-desktop -Destination Desktop
```

使用生成的快捷方式启动 Claude；结束时请使用托盘菜单的“退出”或 `文件 → 退出`（点窗口 X 只是隐藏，不是退出）。Claude 真正退出约 10 秒后，`CoworkVMService` 会停止，Claude 包内残留也会清理。

若脚本被执行策略阻止，可用：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\stayclosed.ps1 status claude-desktop
```

更多命令和说明见 [README.md](README.md)；完整 profile 字段见 [docs/PROFILES.md](docs/PROFILES.md)。

### 当前状态（2026-12-19）

- **v0.1.0 已发布到 GitHub**：<https://github.com/Dmicrocosm/StayClosed>（tag `v0.1.0`）。
- **CI 通过**：GitHub Actions 在 Windows PowerShell 5.1 + Pester 5.7.1 下运行；本地共 **21 个 Pester 测试全部通过**。
- **真实端到端实测**（Claude `19.39161.4.0`）：10:40:53 用 StayClosed 的 `launch claude-desktop` 启动 → 检测到 11 个 Claude 进程 → `文件 → 退出` → 10 秒静默 → 10:41:29 自动停止 `CoworkVMService` → watcher 退出。结束时服务为 `Stopped / Manual`、`Start=3`，无 Claude 进程。
- **尚未包含**：软件更新后自动把自启配置改回来的守护任务（guard task）；这是 [路线图](docs/ROADMAP.md) 的第一项。v0.1 中更新后可重新执行 `apply`。
- 尚未提供 GUI、安装包或代码签名；目前只支持 Windows。

### 安全边界

StayClosed 会按你的配置修改注册表、计划任务、服务、启动项，并结束匹配的进程。请：

- 先 `-DryRun`，确认 profile 内容，再执行实际 `apply`；
- 机器级规则从管理员 PowerShell 执行，且只使用你理解的 profile；
- 谨慎使用 `Start=4`（Disabled）——对 Claude 这类按需启动服务的应用，优先使用 `Manual (Start=3)`；
- 不要写匹配通用进程（如 `node.exe`、`powershell.exe`）的宽泛清理规则；
- 应用更新可能重新创建自启项；v0.1 需要重新 `apply`。

完整内容请阅读 [docs/SAFETY.md](docs/SAFETY.md)。StayClosed 不删除聊天记录、配置、缓存或其他用户数据，不安装驱动，也不联网。

### 文档导航

| 文档 | 内容 |
|---|---|
| [README.md](README.md) · [README.en.md](README.en.md) | 中文 / English 完整说明 |
| [docs/PROFILES.md](docs/PROFILES.md) | Profile schema、五类自启规则、apply/restore/launch 语义 |
| [docs/DESIGN.md](docs/DESIGN.md) | 设计原则、架构、启动/退出状态机、安全边界 |
| [docs/SAFETY.md](docs/SAFETY.md) | 使用前必读：改动范围、权限、进程清理风险 |
| [docs/CLAUDE-CASE-STUDY.md](docs/CLAUDE-CASE-STUDY.md) | Claude Desktop `CoworkVMService` 案例与实测 |
| [docs/ROADMAP.md](docs/ROADMAP.md) | 更新守护任务、更多预设、GUI/打包计划 |
| [docs/releases/v0.1.0.md](docs/releases/v0.1.0.md) | v0.1.0 发布说明（中英双语） |
| [CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) | 贡献指南、安全问题报告流程 |

### 许可证

[MIT](LICENSE) © 2026 StayClosed contributors

StayClosed 是独立开源项目，与 Anthropic 或其他被管理的软件厂商无关；文中出现的产品名称仅用于说明兼容/测试对象。请只在你有权管理的设备上使用。

---

## English

**StayClosed** is an open-source Windows command-line tool that keeps selected apps from auto-starting at login and cleans up their background services and leftover processes after you truly exit them.

It is not a resident service, driver or telemetry agent. Each app is described by a JSON **profile**; the only temporary background process is a hidden PowerShell watcher that runs while the target app is open and exits after cleanup.

- **Repository**: <https://github.com/Dmicrocosm/StayClosed>
- **License**: [MIT](LICENSE)
- **Version**: v0.1.0 (2026-12-19)
- **Requirements**: Windows 10/11, PowerShell 5.1+

### Why

Desktop apps often leave things behind in two places: they start themselves at login, and a service/helper process keeps running after the window closes.

Claude Desktop is a concrete example: clicking the window X only hides Claude to the tray. After a real Quit, all `claude.exe` processes exit but `CoworkVMService` (`cowork-svc.exe`) keeps running. Claude updates also re-register the service as auto-start — while setting the service to `Disabled (Start=4)` can prevent Claude from opening.

StayClosed was extracted from the real fix for this case and generalized into a reusable profile engine. See the [Claude Desktop case study](docs/CLAUDE-CASE-STUDY.md).

### What it does

- **Five auto-start rule types**: `registry-run`, `startup-folder`, `scheduled-task`, `service` (SCM or the registry `Start` value for MSIX packaged services), and `appx-startup-task`.
- **Safe changes**: preview with `apply -DryRun`; real `apply` backs up each changed setting; `restore` reverses the latest backup; machine-level rules need Administrator, user-level rules do not.
- **Exit cleanup**: `launch` starts/monitors the app. Once all target app processes are gone and stay gone for a quiet period (default 10 s), it stops configured services, terminates leftover processes, and the watcher exits.
- **Shortcuts**: create Desktop/Start Menu launch shortcuts or cleanup-only shortcuts via `shortcut`.
- **Read-only discovery**: `discover -Hint <text>` scans Run/RunOnce, Startup folders, scheduled tasks, services and AppX startup tasks, and prints copy-pasteable rule suggestions.
- **Safe defaults**: services default to `Manual (3)`, not `Disabled (4)`; processes that existed before launch are excluded from cleanup unless a rule opts in; `cleanup` refuses to run while the app is still running unless `-Force`.
- **Auditable**: plain PowerShell + JSON, no runtime third-party dependencies. Logs and backups are plain files under `%LOCALAPPDATA%\StayClosed`.

### Quick start

```powershell
git clone https://github.com/Dmicrocosm/StayClosed.git
cd StayClosed

.\stayclosed.ps1 list
.\stayclosed.ps1 status claude-desktop
.\stayclosed.ps1 apply claude-desktop -DryRun

# The real apply needs an elevated PowerShell for this preset:
.\stayclosed.ps1 apply claude-desktop
.\stayclosed.ps1 shortcut claude-desktop -Destination Desktop
```

Use the generated shortcut to start Claude. End Claude with the tray Quit action or `File → Quit` (clicking X only hides it to the tray). About 10 seconds after Claude really exits, `CoworkVMService` is stopped and Claude package leftovers are cleaned up.

If script execution is blocked:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\stayclosed.ps1 status claude-desktop
```

More commands: [README.en.md](README.en.md). Full profile schema: [docs/PROFILES.md](docs/PROFILES.md).

### Status (2026-12-19)

- **v0.1.0 is published on GitHub**: <https://github.com/Dmicrocosm/StayClosed> (tag `v0.1.0`).
- **CI passes**: GitHub Actions runs on Windows PowerShell 5.1 + Pester 5.7.1; **21 Pester tests pass** locally.
- **Live end-to-end test** (Claude `19.39161.4.0`): launched with StayClosed's `launch claude-desktop` at 10:40:53 → 11 Claude processes detected → `File → Quit` → 10 s quiet period → `CoworkVMService` stopped at 10:41:29 → watcher exited. Final state: `Stopped / Manual`, `Start=3`, no Claude processes.
- **Not yet included**: an automatic guard task that restores auto-start settings after app updates — the top item in the [roadmap](docs/ROADMAP.md). In v0.1, re-run `apply` after an update.
- No GUI, installer or code signing yet; Windows only for now.

### Safety boundaries

StayClosed changes the registry, scheduled tasks, services and startup entries according to your profile, and terminates matching processes. Please:

- run `-DryRun` first and review the profile before a real `apply`;
- run machine-level rules from an elevated PowerShell and only use profiles you understand;
- be careful with `Start=4` (Disabled) — for apps that start their service on demand, such as Claude, prefer `Manual (Start=3)`;
- do not write broad cleanup rules that match generic processes such as `node.exe` or `powershell.exe`;
- app updates can re-create auto-start entries; in v0.1, run `apply` again.

Read [docs/SAFETY.md](docs/SAFETY.md) for the full safety notes. StayClosed does not delete chats, configs, caches or other user data; it does not install drivers or make network requests.

### Documentation

| Document | Contents |
|---|---|
| [README.md](README.md) · [README.en.md](README.en.md) | Chinese / English full README |
| [docs/PROFILES.md](docs/PROFILES.md) | Profile schema, five auto-start rule types, apply/restore/launch semantics |
| [docs/DESIGN.md](docs/DESIGN.md) | Design principles, architecture, launch/exit state machine, safety boundaries |
| [docs/SAFETY.md](docs/SAFETY.md) | What it changes, permissions, process-cleanup risks |
| [docs/CLAUDE-CASE-STUDY.md](docs/CLAUDE-CASE-STUDY.md) | Claude Desktop `CoworkVMService` case study and live test |
| [docs/ROADMAP.md](docs/ROADMAP.md) | Update guard task, more presets, GUI/packaging plans |
| [docs/releases/v0.1.0.md](docs/releases/v0.1.0.md) | v0.1.0 release notes (Chinese/English) |
| [CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) | Contribution guide and private vulnerability reporting |

### License

[MIT](LICENSE) © 2026 StayClosed contributors

StayClosed is an independent open-source project and is not affiliated with Anthropic or any other software vendor. Product names are used only to describe compatibility and test targets. Use it only on devices you own or are authorized to manage.

---

## GitHub About 与分享文案 / GitHub About & sharing text

**Repository description (English, already used on GitHub):**

> Prevent selected Windows apps from auto-starting and clean up background leftovers after exit.

**中文简介：**

> StayClosed（防后台）是一个 Windows 开源命令行工具：用 JSON 配置让指定软件不自启，并在真正退出后停止相关服务、清理残留后台进程；支持自动备份/还原与 Claude Desktop 预设。

**Suggested topics:**

`windows` · `powershell` · `autostart` · `background-processes` · `windows-utility` · `privacy` · `claude-desktop` · `cli` · `mit-license`

**分享文案（中文）：**

> 做了一个 Windows 小工具 **StayClosed（防后台）**：按配置阻止软件的登录自启，并在你真正退出它后自动停止相关服务、清理残留后台进程。工具本身不常驻、不联网，支持 `-DryRun`、自动备份、还原和快捷方式；第一个测试过的预设是 Claude Desktop 的 `CoworkVMService`。仓库：<https://github.com/Dmicrocosm/StayClosed>，欢迎试用、提建议或贡献新预设。

**Sharing blurb (English):**

> I built **StayClosed**, a small Windows CLI that keeps selected apps from auto-starting and cleans up their background services/leftovers after a real exit. Profile-driven, with dry-run, backup/restore, shortcuts, discovery, and no resident daemon or telemetry. The first tested preset handles Claude Desktop's `CoworkVMService`. Repository: <https://github.com/Dmicrocosm/StayClosed> — feedback, bug reports and new presets are welcome.
