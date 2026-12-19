# Changelog

All notable changes to StayClosed are documented here. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- `INTRODUCTION.md`: a standalone bilingual (Chinese/English) project overview, status summary, sharing blurbs and suggested GitHub About topics.
- Bilingual v0.1.0 release notes in `docs/releases/v0.1.0.md`, linked from both READMEs and the overview.
- CI status badge, repository link and clone commands in both READMEs; links to the bilingual overview.

## [0.1.0] - 2026-12-19

First public MVP.

### Added

- PowerShell module `StayClosed` and CLI `stayclosed.ps1` for Windows 10/11 + PowerShell 5.1+.
- Profile engine with validation and lookup priority (user data profiles > repo profiles > shipped presets).
- Auto-start rule types:
  - `registry-run` (remove value; backup value data + registry kind; optional `valuePattern` safety check),
  - `startup-folder` (move user/common Startup item to backup; restore),
  - `scheduled-task` (disable; restore previous state),
  - `service` (`scm` or direct registry `Start`; Manual or Disabled target),
  - `appx-startup-task` (HKCU AppModel `State=0`; restore).
- `apply` with `-DryRun`, admin preflight, automatic backups, per-rule results; `restore` with latest/`-BackupPath` and restored-backup renaming.
- `launch` wrapper: AppX/path launchers, attach-if-running, quiet-period exit confirmation, update-relaunch tolerance, service stop, leftover process cleanup, baseline PID exclusion.
- `cleanup` immediate mode (refuses while target app runs unless `-Force`).
- `shortcut`: Desktop/Start Menu/custom destination launch shortcuts and `-CleanupOnly` shortcuts, with icon resolution.
- `discover -Hint <text>`: read-only scan of Run/RunOnce, Startup folders, scheduled tasks, services and AppX startup tasks with `SuggestedRule` output.
- `doctor` environment check; file logging under `%LOCALAPPDATA%\StayClosed\logs`.
- `presets/claude-desktop.json` tested against Claude Desktop 18.35363.2.0 and 19.39161.4.0 on Windows 11: disables `ClaudeStartup`; keeps `CoworkVMService` at Manual (`Start=3`); stops service and cleans package leftovers after a real exit.
- Live end-to-end validation of `launch claude-desktop` against Claude Desktop 19.39161.4.0 (2026-12-19): launch → 11 app processes → real quit → 10s quiet → service stopped and watcher exited.
- 21 Pester 5 tests; GitHub Actions CI; Chinese and English README; profile reference, design, safety, case study and roadmap docs; issue/PR templates; MIT license.

### Notes / limitations

- No automatic update-resilient guard task yet; re-run `apply` after an application update resets auto-start state. See `docs/ROADMAP.md`.
- MSIX packaged services: direct registry `Start` writes require admin and may need a reboot for SCM behavior to refresh.
- No GUI, installer, code signing, telemetry or network functionality.
- Windows only for this release.
