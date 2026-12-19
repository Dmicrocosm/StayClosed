# Presets

Presets are maintained, tested profiles shipped with StayClosed. They are loaded by `Get-StayClosedProfile` / `stayclosed.ps1 list`.

| Preset | App | What it does |
|---|---|---|
| `claude-desktop.json` | Claude Desktop (MSIX) | Disables the app startup task; keeps `CoworkVMService` at Manual (`Start=3`); stops it and cleans Claude package processes after a real exit. Tested with Claude Desktop 18.35363.2.0 and 19.39161.4.0. |

## Adding a preset

1. Find candidate entries with `.\stayclosed.ps1 discover -Hint "<app name>"`.
2. Copy `profiles\example-profile.json` to `presets\<id>.json` (or `profiles\<id>.json` while developing).
3. Fill in `app`, `launch`, `autostart`, `cleanup` and optional `shortcut`.
4. Run `.\stayclosed.ps1 status <id>`, then `.\stayclosed.ps1 apply <id> -DryRun`.
5. Apply for real (elevated if needed), test launch → real quit → cleanup, then `restore`.
6. Document the app version, Windows version, tested actions and any `Start=4` hazards in the profile's `notes` field and PR description.

Only add a preset you have personally tested. Do not include machine-specific paths, usernames or secrets — use `%ProgramFiles%`, `%LOCALAPPDATA%`, `%APPDATA%`, `%USERPROFILE%` environment variables and wildcards.
