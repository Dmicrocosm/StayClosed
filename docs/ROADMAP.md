# Roadmap

## v0.1.0 (current)

- Profile-driven CLI for Windows 10/11 + PowerShell 5.1+.
- Auto-start rules: `registry-run`, `startup-folder`, `scheduled-task`, `service` (SCM or registry), `appx-startup-task`.
- `apply` with dry-run, backups, admin preflight, per-rule result reporting; `restore`.
- `launch` with AppX/path launchers, attach-if-running, quiet-period exit detection, cleanup of services + processes, baseline PID exclusion.
- `cleanup` immediate mode (refuses while app runs unless `-Force`).
- `shortcut` (launch and cleanup-only modes) for Desktop/Start Menu/custom folders.
- `discover` read-only auto-start scan with `SuggestedRule` output.
- `doctor` environment check; logging under the data root.
- `presets/claude-desktop.json`, template profile, Pester tests, CI, docs.

## v0.2 — update-resilient guard & discovery

1. **Automatic guard task** (the main missing piece from the Claude case):
   - `guard install <profile>`: create a SYSTEM scheduled task that re-applies the profile's auto-start rules.
   - Triggers: SCM event 7045 for configured service names (after ~30s) + boot fallback (after ~1 min), mirroring the tested personal guard.
   - Runs an `enforce` command (apply without interactive output; backups optional/rotated).
   - Requires admin; clearly visible in Task Scheduler; `guard remove <profile>`.
   - Must be idempotent, safe if the app is missing, and log to a dedicated guard log.
2. **Draft profile generation** from `discover` (`discover --profile-draft <hint>`), with conservative defaults and explicit review.
3. More tested presets (e.g. other Electron apps with update services, chat apps, launchers). Only include presets with documented version/OS testing.
4. `-Json` output for all commands; `status` exit code option for automation.
5. Log rotation and optional per-profile logs; `-DataRoot` documentation/examples.
6. Additional rules: WMI subscription autostarts? StartupApproved toggles? wildcard scheduled task names? Keep scope cautious.

## v0.3 — usability & distribution

- Optional non-resident tray/GUI configurator (edit profiles, launch, cleanup, view status; exits when closed; no daemon).
- Packaging: Scoop / winget manifest / portable zip; optional MSI; code signing for release artifacts.
- PowerShell 7 CI matrix alongside 5.1; PSScriptAnalyzer.
- Localization (English/Chinese docs; CLI messages).
- Import/export profiles; shareable profile gallery.

## Longer term

- macOS (launchd/agents, process groups) and Linux (systemd user units) backends, keeping the profile/rule model.
- Signed profile verification for shared/community profiles.
- "Safe mode" that previews every change via a diff UI before applying.

## Non-goals

- Kernel-level process blocking or anti-cheat/DRM circumvention.
- Removing arbitrary Windows services or “debloating” the OS by default.
- Deleting user data or app caches.
- A resident service/agent of its own (the only persistent option is an explicit, visible guard task).
- Bypassing app licensing, security boundaries, or enterprise policy.

## Design notes for the guard (from the Claude field test)

- The service DACL for MSIX packaged services denies `sc config`/`Set-Service` even to admins; direct registry write to `Start` is required, and the SCM may need a reboot to reload it.
- SCM logs 7045 when a package update re-registers the service (service name `Claude` in the event data, not `CoworkVMService`); the event query must match both names for robustness.
- Trigger delay (~30s) lets the update finish before the guard rewrites `Start`. If Claude is running at that time, leave the service running; the launcher will stop it on exit.
- Guard runs as `SYSTEM`; standard users cannot list the task without elevation. Keep its log separate and document removal.
- Guarding boot alone is not enough for update re-registration; event 7045 is the key trigger. A boot fallback catches missed events.
