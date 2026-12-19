## Summary

<!-- What and why? Link issues if any. -->

## Type

- [ ] Bug fix
- [ ] New preset / profile
- [ ] New rule type / feature
- [ ] Docs
- [ ] Tests / CI

## Tested on

- StayClosed version / commit:
- Windows version/build:
- PowerShell version:
- Target app/version (for presets/profiles):

## Safety checklist

- [ ] `-DryRun` works and writes no files/backups.
- [ ] Repeated apply is idempotent.
- [ ] Backups capture enough to restore exactly.
- [ ] Missing targets are skipped, not failed.
- [ ] Admin preflight happens before any change.
- [ ] Cleanup rules are narrow and preserve baseline exclusion.
- [ ] No personal data/secrets/paths in profiles, logs or screenshots.
- [ ] Tests added/updated; `Invoke-Pester` passes.
- [ ] Docs updated (Chinese/English README, PROFILE reference when schema changes).

## Notes for reviewers

<!-- Limitations, Start=4 hazards, manual test evidence, screenshots/log excerpts (redacted). -->
