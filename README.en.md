<div align="right"><a href="README.md">中文</a> · <a href="INTRODUCTION.md">Bilingual overview</a> · <a href="docs/releases/v0.1.0.md">v0.1.0 release notes</a></div>

<img src="assets/logo.svg" width="112" align="right" alt="StayClosed logo" />

# StayClosed

**Launch clean. Exit clean.**

![platform](https://img.shields.io/badge/platform-Windows%2010%2F11-0078D6)
![powershell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE)
![license](https://img.shields.io/badge/license-MIT-green)
![version](https://img.shields.io/badge/version-0.1.0-blue)
[![ci](https://github.com/Dmicrocosm/StayClosed/actions/workflows/ci.yml/badge.svg)](https://github.com/Dmicrocosm/StayClosed/actions/workflows/ci.yml)

StayClosed is a small, profile-driven PowerShell tool for Windows that does two focused things:

1. **Keeps selected apps from auto-starting** — disables configured startup tasks, Run values, Startup folder items, scheduled tasks and services (including MSIX packaged services via the service registry `Start` value), with backup/restore.
2. **Cleans up after a real exit** — a generated shortcut starts the app, waits until all target app processes are really gone, then stops configured services and leftover processes; the hidden watcher exits afterwards.

> Built from a real annoyance: **Claude Desktop's `CoworkVMService`**. Clicking the window X only hides Claude to the tray; after a real Quit, `claude.exe` is gone but `cowork-svc.exe` keeps running. Updates also re-register the service as auto-start. StayClosed generalizes that fix into reusable profiles. See [the Claude Desktop case study](docs/CLAUDE-CASE-STUDY.md).

> ⚠️ Read [SAFETY](docs/SAFETY.md) first. StayClosed changes auto-start settings and terminates matching processes according to your profile. Start with `-DryRun`, review your profile, and prefer `Manual (Start=3)` over `Disabled (Start=4)` for services an app may need at launch.

## Features

- **Profile-driven**: one JSON per app; explicit rules, no guessing.
- **Five auto-start rule types**: `registry-run`, `startup-folder`, `scheduled-task`, `service`, `appx-startup-task`. Every change is backed up; restore is one command.
- **Exit cleanup**: `launch` monitors the app, waits for a quiet period, stops services and kills configured leftovers. `cleanup` does the same immediately.
- **Shortcut generator**: desktop / Start Menu launchers and cleanup-only launchers.
- **Read-only discovery**: `discover -Hint <text>` scans Run/RunOnce, Startup folders, scheduled tasks, services and AppX startup tasks and prints copy-pasteable rule suggestions.
- **No resident daemon**: no background service, driver or telemetry. A hidden PowerShell watcher exists only while the target app is open and exits after cleanup.
- **Safe defaults**: services default to `Manual (3)`, not `Disabled (4)`; cleanup excludes processes that existed before launch unless a rule opts in.
- **Auditable**: plain PowerShell + JSON, no external dependencies. Data/logs/backups are plain files under `%LOCALAPPDATA%\StayClosed`.

## Non-goals (v0.1)

- Not a firewall or kernel-level blocker; it does not stop another program or updater from relaunching the app.
- Does not delete chats, sessions, configs, caches or other user data.
- Does not auto-generate complete profiles; `discover` gives candidates you review.
- No automatic post-update guard yet (re-run `apply` after an app update). The event-driven guard task from the Claude case is on the [roadmap](docs/ROADMAP.md).
- Windows 10/11 + PowerShell 5.1+ only; no GUI; no macOS/Linux backend yet.

## Requirements

- Windows 10 / 11
- PowerShell 5.1+ (built into Windows)
- Normal user: `list`, `discover`, `status`, `launch`, `cleanup`, `shortcut`, and user-level rules (HKCU Run, user Startup folder, AppX startup tasks).
- **Administrator**: rules touching `HKLM` Run, Common Startup folder, scheduled tasks, services (including MSIX packaged services like `CoworkVMService`). Run `apply` / `restore` from an elevated PowerShell. `-DryRun` does not need admin.

## Quick start

```powershell
# Clone the repository and enter it
git clone https://github.com/Dmicrocosm/StayClosed.git
cd StayClosed

# If script execution is blocked, run:
# powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\stayclosed.ps1 <command> ...
.\stayclosed.ps1 help
.\stayclosed.ps1 list
.\stayclosed.ps1 doctor

# Read-only discovery for Claude
.\stayclosed.ps1 discover -Hint Claude

# Current state of the Claude preset
.\stayclosed.ps1 status claude-desktop

# Preview, then apply (apply needs an elevated shell for this preset)
.\stayclosed.ps1 apply claude-desktop -DryRun
.\stayclosed.ps1 apply claude-desktop

# Create a launcher shortcut (Desktop by default)
.\stayclosed.ps1 shortcut claude-desktop -Destination Desktop

# Use the shortcut. End Claude with its tray Quit or File > Quit.
# Immediate cleanup (if Claude was opened elsewhere):
.\stayclosed.ps1 cleanup claude-desktop

# Restore the latest backup
.\stayclosed.ps1 restore claude-desktop
```

### Claude Desktop preset (tested Dec 2026)

`presets/claude-desktop.json`:

- disables the app's own startup task `ClaudeStartup` (HKCU AppX state `0`);
- sets `CoworkVMService` `Start` from `2` to `3` (Manual) — **not `4`**;
- `launch`: starts Claude via its AppX id; after all `claude.exe` processes exit and remain gone for 10 seconds, stops `CoworkVMService` and cleans Claude package leftovers plus Claude's Chrome native host;
- observed: Claude `18.35363.2.0 → 19.39161.4.0` auto-update re-registered the service as auto-start; the personal setup uses an extra guard task to restore `Start=3`. In v0.1 `apply` can re-apply manually; an automatic guard is on the roadmap.
- Live end-to-end validation of StayClosed itself (2026-12-19, Claude 19.39161.4.0): `launch claude-desktop` → Claude processes detected (peak 11) → `File → Quit` → 10-second quiet period → service stopped and leftovers cleaned; watcher exited. Final state: `Stopped / Manual`, `Start=3`, no Claude processes.
- Important: **clicking X only hides Claude to the tray**. Use tray Quit or `File → Quit` so `launch` sees a real exit. `cleanup claude-desktop` refuses while Claude is running unless `-Force` is passed.

## How it works

```
profile.json
   ├─ app      : how to recognize the app (process name + path/command line)
   ├─ launch   : how to start it (AppX or executable path)
   ├─ autostart: auto-start entries to disable (5 rule types)
   ├─ cleanup  : services to stop + leftover processes to terminate
   └─ shortcut : optional icon / description

apply   : inspect autostart → backup → disable (admin when needed)
launch  : start/attach → wait until app processes are gone + quiet period → cleanup → exit watcher
cleanup : run the cleanup section now (refuses while app is running)
restore : restore the latest backup and mark it restored
discover: read-only scan of auto-start locations with suggested rules
```

Full schema, matching semantics and examples: **[docs/PROFILES.md](docs/PROFILES.md)**. Architecture and trade-offs: **[docs/DESIGN.md](docs/DESIGN.md)**. Safety model: **[docs/SAFETY.md](docs/SAFETY.md)**.

## Repository layout

```
StayClosed/
├─ stayclosed.ps1              # CLI entry point
├─ src/StayClosed/             # PowerShell module (psd1/psm1 + Private/Public)
├─ presets/                    # maintained, tested presets (claude-desktop)
├─ profiles/                   # user/contributor profiles (example-profile.json is a template)
├─ docs/                       # profiles, design, safety, case study, roadmap
├─ tests/                      # Pester 5 tests
├─ assets/
└─ .github/                    # CI, issue/PR templates
```

## Tests

Requires Pester 5 (installed in CI):

```powershell
Import-Module Pester
Invoke-Pester -Path .\tests\StayClosed.Tests.ps1 -Output Detailed
```

21 tests pass as of 2026-12-19 on Windows 11 / PowerShell 5.1 / Pester 5.7.1. Coverage: module/profile validation; process matching (name/path/command line/baseline exclusion); HKCU Run apply/restore preserving `ExpandString`; user Startup folder apply/restore; AppX startup task apply/restore; safe skipping of missing rules; launch → wait for exit → cleanup (using `ping.exe` as a headless test app); shortcut creation (including explicit `path,index` icons); CLI smoke.

## Roadmap

- Update-resilient guard: scheduled task triggered at boot and on SCM 7045 events to re-apply after app updates.
- Draft profile generation from `discover`; more tested presets.
- `-Json` output, multiple profiles, log rotation.
- Optional non-resident tray/GUI configurator; packaging (Scoop/winget/MSI).
- macOS launchd / Linux systemd backends.

See [docs/ROADMAP.md](docs/ROADMAP.md).

## Contributing

Presets, profiles, docs, tests and bug fixes are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md). Report security issues privately as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) © 2026 StayClosed contributors

> StayClosed is an independent open-source project and is not affiliated with Anthropic or any managed software vendor. Product names are used only to describe compatibility/test targets. Use it only on devices you own or are authorized to manage.
