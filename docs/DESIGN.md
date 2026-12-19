# Design

## Goal

Make selected Windows apps behave predictably in two dimensions:

1. **They do not start on their own** (login/boot auto-start).
2. **When the user exits them, they do not leave background tasks behind** — and the cleanup tool itself does not become another background resident.

StayClosed is deliberately narrow: it does not “optimize” services globally, does not block apps from running, and does not try to defeat DRM/anti-cheat. It acts on an explicit per-app profile.

## Why PowerShell?

- The Windows integration points we need (registry, SCM, Task Scheduler, CIM/WMI, AppX AppModel registry data, COM shortcuts) are all available in Windows PowerShell 5.1 with no build step or third-party modules.
- The project is transparent and easy to audit: users can read every action and run with `-DryRun`.
- CI on `windows-latest` can run the same Pester tests without installing an SDK.
- A compiled GUI/installer can be layered on later; the engine and profile format stay.

Trade-offs: less “app-like” than a native GUI, no code signing/packaging yet, and PowerShell execution policy may require `-ExecutionPolicy Bypass`. These are accepted for v0.1 and tracked in the roadmap.

## Architecture

```
stayclosed.ps1 (CLI)
   │  list / discover / status / apply / restore / launch / cleanup / shortcut / doctor
   ▼
StayClosed PowerShell module
   ├─ Profiles       load + validate + lookup (priority: data profiles > repo profiles > presets)
   ├─ Autostart      per-type state inspection / apply / restore
   ├─ Backups        backup directories + backup.json + latest lookup
   ├─ Processes      CIM process snapshot, matching, service stop, cleanup
   ├─ Launch         app launch types + exit/quiet state machine
   ├─ Discovery      read-only auto-start scan + suggested rules
   └─ Shortcut       WScript.Shell .lnk creation
```

Data root (default `%LOCALAPPDATA%\StayClosed`, override `STAYCLOSED_HOME` / `-DataRoot`):

```
profiles/        user profiles (highest lookup priority)
logs/stayclosed.log
backups/<timestamp>-<profileId>/backup.json
backups/<timestamp>-<profileId>/files/...
```

## Profile model

A profile separates **identity** (`app`), **launch**, **auto-start policy** (`autostart`), and **post-exit cleanup** (`cleanup`). This separation matters: cleanup rules may include helpers that are not part of the app's own process set, and auto-start entries may be services/packaged tasks that are not files.

Matching semantics: within a list (names, paths, command lines) conditions are ORed; across categories they are ANDed. This lets a rule say “process named `claude` **and** executable under `...\WindowsApps\Claude_*`” without touching an independent `claude.exe` CLI.

## Auto-start rules

| Type | Read | Apply | Restore | Admin |
|---|---|---|---|---|
| `registry-run` | value existence/data/kind in a given registry key | remove value | recreate exact value/kind | HKLM only |
| `startup-folder` | matching files in user/common Startup dir | move to backup/files | move back | common only |
| `scheduled-task` | task state | `Disable-ScheduledTask` | re-enable if originally enabled | yes |
| `service` | SCM `StartType` or registry `Start` | `Set-Service` or registry `Start=3/4` | restore original | yes |
| `appx-startup-task` | `State` under HKCU `AppModel\SystemAppData\<PFN>\<TaskId>` | set `State=0` | restore original `State` | no |

Absent entries (value/task/key/service not found) are treated as “nothing to do” and reported as `SKIPPED`, not failures. A registry value that does not match `valuePattern` is skipped for safety.

### Why not always use SCM for services?

MSIX packaged services (like Claude's `CoworkVMService`) have a service DACL that grants `SERVICE_CHANGE_CONFIG` only to the AppX service SID; even elevated administrators get `Access is denied` from `sc config`/`Set-Service`. The registry `Start` value under `HKLM\SYSTEM\CurrentControlSet\Services\<name>` is writable by Administrators, so the `service` rule with `method: "registry"` writes it directly. The SCM may not reload the value until reboot; the tool logs this.

### Why `Start=3` instead of `Start=4`?

For apps that start their service on demand, `Disabled (4)` can make the app fail to open (Claude Desktop is a documented case; see [CLAUDE-CASE-STUDY.md](CLAUDE-CASE-STUDY.md)). `Manual (3)` prevents boot auto-start while allowing the app to start the service when it runs. The tool supports both, defaults to Manual, and the Claude preset explicitly documents the hazard.

## Apply / restore flow

`apply`:

1. Resolve + validate profile.
2. Inspect every rule's current state (read-only).
3. If any inspection error: abort, no changes.
4. If all compliant: return success (no backup written).
5. `-DryRun`: print plan, no changes.
6. If any pending rule needs admin and the process is not elevated: fail before changing anything.
7. Create a backup directory; apply each pending rule, collecting backup entries.
8. Save `backup.json` (even if a later rule fails; entries already applied are recorded) and return per-rule results.

`restore`:

1. Resolve latest active backup for the profile (only `backup.json` files are considered).
2. Admin preflight for entries requiring it.
3. Restore each entry; failure keeps the backup and reports.
4. On full success, rename `backup.json` → `backup.restored-<timestamp>.json`, so it is no longer the “latest” backup.

Backups are per-change, not full system snapshots. Only StayClosed-managed settings are recorded.

## Launch / exit state machine

```mermaid
stateDiagram-v2
    [*] --> LaunchOrAttach
    LaunchOrAttach --> WaitStartup: launched
    LaunchOrAttach --> Watch: already running (attach)
    WaitStartup --> Watch: app processes detected
    WaitStartup --> Failed: startup timeout (no cleanup)
    Watch --> Watch: app processes present
    Watch --> Quiet: process count = 0
    Quiet --> Watch: app reappears within quietSeconds
    Quiet --> Cleanup: quietSeconds elapsed + recheck empty
    Cleanup --> [*]: stop services + kill leftovers, exit watcher
    Failed --> [*]
```

- **App detection** uses `app` process rules against a CIM snapshot.
- **Baseline**: before launch, processes matching any `cleanup.processes` rule are recorded by PID and excluded from cleanup unless the rule sets `includeBaseline: true`.
- **Quiet period** (default 10s) absorbs update relaunch windows. A relaunch resets the timer and continues watching.
- **No app detected** within `startupTimeoutSeconds`: return failure without cleanup (do not stop pre-existing services on a failed launch).
- **Cleanup** stops configured services (waiting up to `waitSeconds`), then kills matching leftover processes from a fresh snapshot. It never changes `Start` or system settings.
- **No daemon**: the watcher is a per-session hidden `powershell.exe` launched by the shortcut/command; it exits after cleanup. If the user only hides the app to the tray, the watcher keeps running because the app still is.

`cleanup` (standalone) runs the same cleanup but refuses if app processes exist, unless `-Force`. With `-Force`, baseline is empty, so cleanup rules may kill the running app — use deliberately.

## Discovery

`discover` is read-only and scans registry Run/RunOnce, Startup folders, scheduled tasks, services (including packaged services), and HKCU AppModel startup tasks. Each hit includes a compact `SuggestedRule` JSON object. It is a starting point for a profile, not an auto-apply mechanism; profiles should be reviewed and narrowed (especially name-only rules).

## Shortcuts

`shortcut` writes a `.lnk` whose target is `powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "<repo>\stayclosed.ps1" launch "<id>" -Quiet`. Cleanup-only shortcuts use `cleanup` instead. This preserves the “no daemon” property: only double-clicking the shortcut starts a watcher, and only while the target app is open. The `.lnk` embeds the repo path; moving the repo requires recreating shortcuts.

## Safety boundaries

- No network access, no telemetry, no auto-update.
- No changes to WindowsApps package files/manifests, service ACLs, ownership, drivers or firewall.
- No user-data deletion.
- Admin operations are explicit in profile rules; never silently self-elevated.
- Defaults reduce catastrophic outcomes (Manual vs Disabled; baseline exclusion; cleanup refusal while app running; valuePattern; dry-run; backups).
- The limits are documented in [SAFETY.md](SAFETY.md).

## Testing

- Pester 5 tests in `tests/` use only disposable HKCU keys, unique Startup files and fake AppModel keys; they clean up after themselves.
- `launch` is tested with `ping.exe` as a headless short-lived target; real UI testing was done manually with Claude Desktop (tray quit vs window close, update relaunch, cleanup).
- CI runs on Windows with PowerShell 5.1 and Pester 5.7.1.

## Known limits / future work

- App updates can re-enable auto-start entries; the event-driven guard task is roadmap.
- MSIX packaged services require registry writes and a reboot for SCM cache to refresh.
- No GUI/tray configurator; no code signing/packaging yet.
- PowerShell 5.1 is the minimum; PowerShell 7 compatibility is expected but only covered indirectly by CI on Windows PowerShell.
- macOS/Linux backends are out of scope for v0.1; the profile/rule model leaves room for launchd/systemd implementations later.
