# Contributing

Thanks for helping make StayClosed better. This project touches auto-start entries and process cleanup, so correctness and restraint matter more than feature count.

## Ground rules

- Be respectful; follow [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
- Do not include personal paths, usernames, tokens, chat contents or screenshots with private data in issues, profiles or tests.
- Only add a preset you have tested on a real installation. State the app version, Windows version and tested actions in the profile `notes` and PR description.
- Security issues go through [SECURITY.md](SECURITY.md), not public issues.

## Development setup

Requirements:

- Windows 10/11
- Windows PowerShell 5.1+ (CI uses Windows PowerShell)
- [Pester 5](https://www.powershellgallery.com/packages/Pester) for tests

```powershell
# Install Pester 5 for the current user (or use any Pester 5 module path)
Install-Module Pester -Scope CurrentUser -Force -SkipPublisherCheck

# From the repo root
Import-Module Pester
Invoke-Pester -Path .\tests\StayClosed.Tests.ps1 -Output Detailed
```

Quick manual smoke:

```powershell
.\stayclosed.ps1 doctor
.\stayclosed.ps1 list
.\stayclosed.ps1 status claude-desktop
.\stayclosed.ps1 discover -Hint Claude
```

Tests temporarily create unique HKCU keys, a unique user Startup file and a fake AppModel key, then remove them. `launch` is tested with `ping.exe` as a headless short-lived app. Do not point the test suite at a real target app; use `-DryRun` and disposable profiles for manual experiments.

## What to contribute

- **Profiles/presets**: start from `profiles/example-profile.json`; use `discover -Hint <app>`; prefer `processNames + pathGlobs` over name-only rules; prefer service `manual` over `disabled`; explain any `Start=4` hazard.
- **Rule types**: new auto-start mechanisms need: validation, read-only status, apply + backup, restore, admin preflight, a test, and docs. Avoid rules that broadly delete settings.
- **Docs**: keep the Chinese and English READMEs roughly in sync; update `docs/PROFILES.md` for schema changes.
- **Bug fixes**: include steps to reproduce, PowerShell version, Windows version, profile and relevant log lines (redact paths).

## Safety checklist for PRs

- [ ] `-DryRun` works and does not write files/backups.
- [ ] Apply is idempotent; repeated apply makes no extra changes.
- [ ] Backups capture enough to restore exactly (value kind, task state, service start, AppX State, Startup file path).
- [ ] Missing targets are reported as `SKIPPED`, not failures.
- [ ] Admin-required rules are refused before any change when not elevated.
- [ ] Cleanup rules are narrow; baseline exclusion is preserved for `launch`.
- [ ] Tests added/updated; `Invoke-Pester` passes.
- [ ] Docs updated; no personal data.

## Code style

- PowerShell compatible with Windows PowerShell 5.1; avoid PS 7-only syntax.
- Use approved verbs (`Get-`, `Set-`, `Invoke-`, `New-`, `Test-`, `Stop-`, `Restore-` internal).
- Keep code ASCII (Windows PowerShell 5.1 reads BOM-less scripts as ANSI; Chinese/emoji in `.ps1` can break parsing). Put non-ASCII text in `.md`/`.json` files.
- Use `-LiteralPath` for user/config paths; quote/expand paths carefully.
- Log actions via `Write-StayClosedLog`; do not leak secrets.
- Keep functions small and testable; no external dependencies in the runtime module.

## Commit / PR

- Small, focused commits with a clear subject (e.g. `feat: add startup-folder rule`, `fix: preserve ExpandString on restore`).
- PR description: what/why, test evidence, risk notes, linked issue.
- Never commit logs, backups, `.lnk` files, local profiles with secrets, or test artifacts.
- By contributing you agree your contribution is licensed under the MIT License.
