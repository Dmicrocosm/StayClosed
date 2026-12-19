# Profiles

Put your own profiles here as `<id>.json`. `example-profile.json` is a commented template (id `example-app`); copy it, change the id and every value.

Lookup priority (highest first):

1. `%LOCALAPPDATA%\StayClosed\profiles\<id>.json` — local overrides, never committed.
2. `profiles\<id>.json` — this folder; commit if you want to share.
3. `presets\<id>.json` — shipped, tested presets.

Validate a new profile before applying:

```powershell
.\stayclosed.ps1 status my-app
.\stayclosed.ps1 apply my-app -DryRun
```

Guidelines:

- Use `discover -Hint <app>` to find real auto-start entries and copy their `SuggestedRule` objects.
- Prefer `processNames` + `pathGlobs` over name-only matching; use env vars/wildcards instead of machine-specific paths.
- Prefer `service` action `manual` over `disabled`; document any `Start=4` hazard in `notes`.
- Never put tokens, usernames, private paths or personal data in a profile you commit.
- Tested profiles for common apps are welcome in `presets/` — see [CONTRIBUTING.md](../CONTRIBUTING.md).

Full schema: [docs/PROFILES.md](../docs/PROFILES.md). Template: [example-profile.json](example-profile.json).
