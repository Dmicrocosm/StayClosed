# Safety

StayClosed is a small administrative tool: it changes auto-start settings and terminates matching processes **according to your profile**. Treat profiles like code — read them before applying.

## What StayClosed changes

Depending on the profile, `apply` may:

- remove a value from `HKCU`/`HKLM` `Run`/`RunOnce`;
- move a file out of the user/common Startup folder;
- disable a Windows scheduled task;
- change a Windows service startup type (`Manual` or `Disabled`), including the registry `Start` value for MSIX packaged services;
- set an AppX startup task's `State` to `0` (disabled).

`launch` / `cleanup` may:

- stop configured Windows services;
- terminate configured processes matching names/paths/command lines (after a real exit, or on `cleanup`).

StayClosed does **not** delete chats, session files, configs, caches or other user data. It does not edit files inside `WindowsApps` or package manifests, does not install drivers, and does not make network requests.

## Before you apply

1. **Read the profile.** `discover -Hint <text>` and `status` help you see what exists; `apply -DryRun` shows what would change.
2. **Run `-DryRun` first.** Confirm the rules and target values.
3. **Backups are automatic.** `apply` writes `backup.json` (and moved Startup files) under `%LOCALAPPDATA%\StayClosed\backups`; `restore` reverses the latest active backup. Backups are not a substitute for a system backup; they only cover StayClosed-managed entries.
4. **Elevation.** Machine-level rules require an elevated PowerShell. StayClosed does not silently self-elevate; run it from an Administrator terminal when required. `-DryRun` works without elevation.
5. **Prefer `Manual (Start=3)` over `Disabled (Start=4)`.** Some apps (notably Claude Desktop's `CoworkVMService`) can fail to open when a service they start on demand is Disabled. StayClosed's Claude preset deliberately uses Manual.
6. **SCM cache.** For packaged services, `apply` writes `Start` directly to the registry because the service ACL denies `sc`/`Set-Service`. The Service Control Manager may keep the old behavior until reboot. `apply` does not stop a running service; use `cleanup` or `launch`.
7. **App updates may reset settings.** Auto-start entries can be re-created by installers/updaters. v0.1 does not install a persistent guard; re-run `apply` after updates, or watch the [roadmap](ROADMAP.md).

## Process-cleanup safety

- `launch` waits for **all** processes matching `app` to exit and then remain gone for `quietSeconds` (default 10s), so an update relaunch inside that window is not mistaken for an exit.
- Cleanup process rules only kill processes matching their `processNames` / `pathGlobs` / `commandLineGlobs`. If a rule has both a name and a path glob, **both** must match. Avoid name-only rules for common executables.
- `launch` records matching cleanup-rule process IDs **before** starting the app and excludes them by default (`includeBaseline: false`), so pre-existing processes (for example an independent Claude Code CLI) are not killed. A rule can opt in with `includeBaseline: true`.
- Only use cleanup rules that target the app's own services/helpers. Do not write rules matching generic processes such as `node.exe` or `powershell.exe` without narrow path/command-line constraints.
- `cleanup` refuses to run while `app` processes are still alive; `-Force` overrides this and can terminate a running app (unsaved work may be lost).
- `cleanup`/`launch` run as the current user. Stopping a service is allowed only if that service's DACL permits it (for `CoworkVMService`, `Authenticated Users` can start/stop); otherwise `Stop-Service` fails and is reported. StayClosed never edits service ACLs or takes ownership.
- Clicking a window's X is often **not** an exit (Claude hides to tray). StayClosed waits for actual process exit; if the app is still in the tray, cleanup will not run. Use the app's real Quit action, or run `cleanup` after quitting.
- `cleanup -Force` and `launch` may terminate helpers that the app would normally stop itself; this is intentional but can lose in-memory state in those helpers.

## Data and telemetry

- No network code; no telemetry; no auto-update.
- Logs, backups and data live under `%LOCALAPPDATA%\StayClosed` (override with `-DataRoot` or `STAYCLOSED_HOME`). Logs include process names/PIDs/paths and rule names — review before sharing.
- `discover`, `status`, `list`, `doctor` are read-only (except `doctor` writes a temporary probe file under the data dir).
- `shortcut` writes a `.lnk` file (desktop/Start Menu/your chosen folder) that points at `stayclosed.ps1` with an absolute repo path.

## Trust and supply chain

- Profiles are executable policy: a malicious profile could, for example, target `powershell.exe` processes or a system service. Only use profiles you understand, especially when running elevated.
- Presets in this repo are maintained and tested; user/third-party profiles are not vetted by StayClosed.
- There is no code signing or packaged installer yet; run from a clone you trust and verify the remote/branch you pulled.
- Report vulnerabilities privately per [SECURITY.md](../SECURITY.md).

## Recovery

- `restore <profile>` restores the latest active backup. If a restore entry fails (e.g. destination file exists), the backup file is kept; fix the blocker and re-run with `-BackupPath`.
- Manual recovery is straightforward: each backup's `backup.json` records the original value/state. See [PROFILES.md](PROFILES.md) for the fields.
- If a service start type was changed and you need it back immediately, use `restore` (elevated) and reboot if SCM behavior still lags.
- If you accidentally killed a process, restart the app; StayClosed does not remove program files or user data.

## Legal / scope

Use StayClosed only on devices you own or are authorized to manage. It is not affiliated with Anthropic or other software vendors. Product names are used only to describe compatibility and test targets.
