# Case study: Claude Desktop's CoworkVMService

This project started from a concrete Windows annoyance in December 2026. The findings below are what shaped StayClosed's design; no personal account or host data is included.

## Symptoms

- After opening and closing Claude Desktop, a `cowork-svc.exe` process remained in Task Manager. Its service was named `CoworkVMService`, displayed as **Claude**, and ran as `LocalSystem`.
- Windows' app startup toggle for Claude was already off (the app's `ClaudeStartup` task was disabled), yet the service still started at boot.
- Clicking the window's X made the window disappear; it had not exited — Claude hides to the **tray**. Only tray **Quit** / **File → Quit** ends the app.

## Root cause

Claude Desktop's MSIX manifest declares two independent mechanisms:

1. A per-user AppX **startup task** (`ClaudeStartup`, `Enabled="false"` by default) — this is what Task Manager's Startup tab controls.
2. A Windows **packaged service** (`CoworkVMService`, `StartupType="auto"`, `StartAccount="localSystem"`) — started by the Service Control Manager at boot, independent of the startup task.

So disabling Claude's startup item stops `Claude.exe` at login, but not `CoworkVMService`.

Additional observations:

- Opening Claude starts the service on demand. After a true quit (`claude.exe` processes all exit), the service keeps running. That is the "one process" left behind.
- Clicking X only hides Claude to the tray; the app processes are still alive, so a cleanup tool must wait for a real exit.
- A silent Claude update (`18.35363.2.0 → 19.39161.4.0` on 2026-12-19) re-registered the service through the MSIX deployment path. System events showed `7040` (start type changed to Disabled during servicing) followed by `7045` (service installed with `StartType=自动启动`), which reset `Start` to `2`. A manual `Start=3` fix would be undone by the next update unless guarded.

## Why not `Start=4` (Disabled)?

Community reports for Claude Desktop say a disabled service can make the app fail to open ("This application cannot be opened") because the app tries to start the service when launching. `Manual (Start=3)` blocks boot auto-start while leaving on-demand start possible. Relevant upstream reports:

- [#57371 — provide a way to disable the bundled Cowork background service](https://github.com/anthropics/claude-code/issues/57371)
- [#76357 — Windows MSIX update/relaunch failures and `Start=3` vs `Start=4` findings](https://github.com/anthropics/claude-code/issues/76357)

StayClosed therefore supports `Disabled`, but defaults services to `Manual` and documents the hazard.

## How the production fix was scoped

The original (personal) fix had three parts:

1. Stop the service; write `HKLM\SYSTEM\CurrentControlSet\Services\CoworkVMService\Start = 3` (direct registry write, because the packaged service DACL rejects `sc config`/`Set-Service` even elevated).
2. Add an optional SYSTEM scheduled task (`ClaudeAutostartGuard`) triggered by:
   - System event 7045 for service name `Claude`/`CoworkVMService` (after 30s), and
   - boot (after 1 minute).
   It reset `Start` to 3 and stopped an orphan service when the Claude app was not running.
3. Add a launcher shortcut/wrapper that starts Claude, waits until all `claude.exe` processes exit and stay gone for 10 seconds, then stops `CoworkVMService` and cleans Claude package leftovers.

In December 2026 the guard task was validated live: after the 09:56 update re-registered the service as auto-start, the guard ran at 09:57:22, wrote `Start=3`, and left the running service alone because Claude was open. The launcher then stopped the service at 09:58:12 after a real quit. Later tests covered attaching to an already-running Claude, a cleanup-only shortcut, and a window-X hide (which correctly did **not** trigger cleanup while Claude was still in the tray).

StayClosed's own `launch claude-desktop` was validated live with Claude `19.39161.4.0` on 2026-12-19: launch at 10:40:53, Claude process count grew to 11, `File → Quit` was invoked, processes hit zero at 10:41:15, the 10-second quiet period ended at 10:41:27, `CoworkVMService` stopped at 10:41:29, and the watcher exited. Final state: `Stopped / Manual`, `Start=3`, no Claude processes.

## How StayClosed generalizes it

`presets/claude-desktop.json` expresses the same policy without hard-coding the package version:

| Production action | StayClosed rule |
|---|---|
| Disable Claude's own Run-on-startup task | `appx-startup-task` (`ClaudeStartup`, target `State=0`) |
| Set `CoworkVMService` to Manual via registry | `service`, `method: "registry"`, `action: "manual"` |
| Stop the service after Claude really exits | `cleanup.services: [CoworkVMService]` |
| Kill Claude package leftovers / Chrome native host | `cleanup.processes` using `%ProgramFiles%\WindowsApps\Claude_*` and `%LOCALAPPDATA%\Claude-Data\*` / `%APPDATA%\Claude\*` |
| Start Claude properly | `launch.type: "appx"`, `appId: "Claude_pzs8sxrjxfjjc!Claude"` |
| Version-independent matching | process/path globs (`WindowsApps\Claude_*`) and fixed service name |

The 10-second quiet period is deliberate: the real update quit and relaunched Claude in about 5 seconds. A watcher must not treat that as a final exit.

## What StayClosed v0.1 does not automate yet

The event-driven guard task is **not** installed automatically by v0.1. If a Claude update resets `Start` to 2, the user needs to re-run `apply claude-desktop` (elevated), or use their own guard. A generic guard design is the top item in [ROADMAP.md](ROADMAP.md). The preset is still useful without it: the launch shortcut handles the every-day "leave one process" problem, and `apply -DryRun`/`apply` makes the auto-start fix repeatable.

## Reproducing the observations

Roughly:

```powershell
# Before applying: find the service/task
.\stayclosed.ps1 discover -Hint Claude

# Inspect raw facts (read-only)
Get-Service CoworkVMService | Select Name, Status, StartType
(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\CoworkVMService').Start
Get-Process -Name Claude,claude,cowork-svc -ErrorAction SilentlyContinue

# Preview and apply the preset (apply elevated for this preset)
.\stayclosed.ps1 apply claude-desktop -DryRun
.\stayclosed.ps1 apply claude-desktop

# Watch the 7045/7040 events around an update
Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Service Control Manager'; StartTime=(Get-Date).AddDays(-7)} |
  Where-Object { $_.Message -match 'CoworkVMService|Claude' } |
  Select-Object TimeCreated, Id, Message
```

Do not use Claude's package files as a test bed; use [SAFETY.md](SAFETY.md) and start with `-DryRun`.
