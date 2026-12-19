# Profile reference

A profile is a JSON file describing one application: how to recognize it, how to launch it, which auto-start entries to disable, and what to clean up after it exits.

## Where profiles live

Lookup order (highest priority first):

1. `<data-root>\profiles\<id>.json` — default `%LOCALAPPDATA%\StayClosed\profiles`; local overrides.
2. `<repo>\profiles\<id>.json` — your profiles; commit them if you want to share.
3. `<repo>\presets\<id>.json` — shipped, maintained presets.

`<id>` is the file name without `.json`. You can also pass an explicit path to a JSON file wherever a profile is accepted: `.\stayclosed.ps1 status .\profiles\my-app.json`.

Copy `profiles/example-profile.json` to start. Validate with:

```powershell
.\stayclosed.ps1 status my-app
.\stayclosed.ps1 apply my-app -DryRun
```

## Top-level fields

| Field | Required | Type | Notes |
|---|---|---|---|
| `schemaVersion` | no | number | Currently `1`; informational. |
| `id` | yes | string | Lowercase letters, digits, dot, underscore, hyphen; must start with a letter/digit. Used as the profile identity. |
| `name` | yes | string | Human-readable name. |
| `description` | no | string | Shown by docs/CLI help; not printed by default status. |
| `homepage` | no | string | Informational. |
| `notes` | no | string | Safety notes / tested versions. Keep hazards here. |
| `app` | yes | object | Process matching for the target app (see below). |
| `launch` | no | object | Needed for `launch` and launch shortcuts. |
| `autostart` | no | array | Rules to disable/prohibit auto-start. |
| `cleanup` | no | object | Services/processes to clean after exit or with `cleanup`. |
| `shortcut` | no | object | Icon/description for `shortcut`. |

Unknown fields are tolerated (forward compatibility). Required fields and supported rule types are validated when a profile is loaded.

## `app`: process matching

```json
"app": {
  "processNames": ["Claude", "claude"],
  "pathGlobs": ["%ProgramFiles%\\WindowsApps\\Claude_*\\app\\Claude.exe"],
  "commandLineGlobs": []
}
```

- At least one of `processNames`, `pathGlobs`, `commandLineGlobs` must be non-empty.
- `processNames` compares (case-insensitive) against the process base name (with or without `.exe`).
- `pathGlobs` compares the executable path using PowerShell wildcards (`*`, `?`).
- `commandLineGlobs` compares the full command line.
- **Across categories the conditions are ANDed; within a list they are ORed.** `processNames: ["Claude"]` + `pathGlobs: ["...\\Claude_*"]` means "named Claude **and** running from a Claude package path" — so a standalone `claude.exe` CLI is not treated as Claude Desktop.
- Environment variables (`%ProgramFiles%`, `%LOCALAPPDATA%`, `%APPDATA%`, `%USERPROFILE%`, `%SystemRoot%`, ...) are expanded in globs.
- `launch` treats the app as running if any process matches `app`; cleanup rules have their own matching objects with the same fields.

## `launch`

```json
"launch": { "type": "appx", "appId": "Claude_pzs8sxrjxfjjc!Claude" }
```

or

```json
"launch": {
  "type": "path",
  "path": "%ProgramFiles%\\Example App\\ExampleApp.exe",
  "arguments": "--minimized",
  "workingDirectory": "%ProgramFiles%\\Example App"
}
```

- `type: "appx"`: starts `shell:AppsFolder\<appId>`. `appId` has the form `PackageFamilyName!AppId` (find it with `discover` or `Get-StartApps`).
- `type: "path"`: starts an executable with optional arguments/working directory. The arguments string is passed as-is.
- If the app is already running, `launch` attaches to the existing process set instead of starting another instance.
- `launch` only acts when the **last matching app process exits**; if the app hides to the tray, processes remain and the watcher keeps waiting.

## `autostart` rules

Each rule needs a unique `id` within the profile and a `type`. `description` is optional. `action` is accepted for readability on rule types where only disabling is meaningful; currently the action is fixed per type (except `service`).

### `registry-run`

Remove a value from a Run/RunOnce key and restore it later.

```json
{
  "id": "my-run-value",
  "type": "registry-run",
  "key": "HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Run",
  "name": "MyApp",
  "valuePattern": "MyApp\\.exe",
  "action": "disable"
}
```

- `key` must start with `HKCU:` or `HKLM:` (full registry provider path).
- `name`: exact value name (not a wildcard).
- `valuePattern` (optional, regex): if the existing value does **not** match, the rule is marked `SKIPPED` and left untouched. Use this to avoid deleting a value that now belongs to something else.
- Backup records the value, its data and registry type (e.g. `String`, `ExpandString`); restore recreates the exact kind.
- Admin required for `HKLM:` keys, not for `HKCU:`.

### `startup-folder`

Move a file from the user or common Startup folder to the backup directory.

```json
{
  "id": "my-startup-shortcut",
  "type": "startup-folder",
  "scope": "user",
  "name": "MyApp.lnk",
  "action": "disable"
}
```

- `scope`: `user` (default; current user's Startup folder) or `common` (all users; admin required).
- `name`: file name or wildcard, e.g. `MyApp*.lnk`. Matching files are moved to `<backup>\files\` and restored to their original path.
- If the file cannot be restored because a file already exists at the destination, restore reports an error and leaves the backup intact.

### `scheduled-task`

Disable a Windows scheduled task.

```json
{
  "id": "my-updater-task",
  "type": "scheduled-task",
  "taskName": "MyApp Updater",
  "taskPath": "\\MyApp\\",
  "action": "disable"
}
```

- `taskName` exact; `taskPath` defaults to `\` and must start with `\`.
- Apply runs `Disable-ScheduledTask`; restore re-enables if the original state was not `Disabled`.
- Admin required (the tool conservatively requires elevation for task rules). If the task does not exist, the rule is `SKIPPED` (nothing to do).

### `service`

Change a Windows service startup type. Two methods:

```json
{
  "id": "my-service",
  "type": "service",
  "serviceName": "MyService",
  "method": "scm",
  "action": "manual"
}
```

- `method: "scm"` (default): uses `Set-Service -StartupType Manual|Disabled`; suitable for classic Win32 services. Admin required.
- `method: "registry"`: writes `HKLM\SYSTEM\CurrentControlSet\Services\<serviceName>\Start` (`3` = Manual, `4` = Disabled). Required for MSIX packaged services such as `CoworkVMService`, whose service DACL denies `sc`/`Set-Service` even to administrators. Admin required.
- `action`: `manual` (default; target `Start=3` / `Manual`) or `disabled` (target `Start=4` / `Disabled`).
- **Prefer `manual`.** `Disabled` can prevent an app from opening if it tries to start the service at launch — this was observed/reported for Claude Desktop's `CoworkVMService`.
- For `method: "registry"`, the SCM may keep the old start behavior cached until reboot; `apply` does not reboot or stop a running service. `cleanup`/`launch` handle stopping after exit.
- `apply` changes the start type only; to stop a currently running service use `cleanup` or stop it manually.
- If the service does not exist, the rule is `SKIPPED`.

### `appx-startup-task`

Disable a packaged app's own startup task (the "Run at login" toggle for Store/MSIX apps).

```json
{
  "id": "my-appx-startup",
  "type": "appx-startup-task",
  "packageFamily": "MyPackage_1234567890abc",
  "taskId": "MyAppStartup",
  "action": "disable"
}
```

- Target registry key: `HKCU\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\<packageFamily>\<taskId>`, value `State`.
- Apply sets `State=0` (disabled); restore writes back the original numeric state.
- No admin required. If the key is missing (app not installed/registered for this user), the rule is `SKIPPED`.
- Find `packageFamily` and `taskId` with `discover` or by inspecting the keys under `SystemAppData`.

## `cleanup`

```json
"cleanup": {
  "quietSeconds": 10,
  "startupTimeoutSeconds": 60,
  "pollSeconds": 2,
  "services": [
    { "name": "MyService", "stop": true, "waitSeconds": 15 }
  ],
  "processes": [
    {
      "id": "my-leftovers",
      "description": "helpers left after exit",
      "processNames": ["MyHelper"],
      "pathGlobs": ["%ProgramFiles%\\MyApp\\*"],
      "commandLineGlobs": [],
      "includeBaseline": false
    }
  ]
}
```

| Field | Default | Meaning |
|---|---|---|
| `quietSeconds` | `10` | After app processes hit zero, wait this long; if the app reappears (e.g. update relaunch), keep watching. `0` is allowed. |
| `startupTimeoutSeconds` | `60` | How long `launch` waits for the app to appear after starting it. |
| `pollSeconds` | `2` | Polling interval. |
| `services` | `[]` | Services to stop after exit / in `cleanup`. `stop` defaults to `true`; `waitSeconds` defaults to `15`. |
| `processes` | `[]` | Extra processes to terminate after exit / in `cleanup`. Matching uses the same semantics as `app`. |

`includeBaseline` defaults to `false`: any process matching a cleanup rule **before** `launch` started is recorded as baseline and is not killed. Set `includeBaseline: true` only if you also want to terminate pre-existing matching processes (e.g. leftovers from an earlier session).

`cleanup` refuses to run while `app` processes are still present unless `-Force` is passed. `launch` only runs cleanup after app processes have been gone for `quietSeconds`.

## `shortcut`

```json
"shortcut": {
  "icon": "%ProgramFiles%\\WindowsApps\\Claude_*\\app\\Claude.exe",
  "description": "Start Claude; clean up after exit."
}
```

- `icon`: optional path (or wildcard path) to an `.ico`/`.exe`/`.dll`; the first match is used with index `0`. If missing/unresolvable, the PowerShell icon is used. You can override from the CLI with `-Icon "C:\path\app.exe"` or `-Icon "C:\path\app.exe,0"`.
- `description`: shortcut tooltip / comments.
- Shortcut target: `powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "<repo>\stayclosed.ps1" launch "<id>" -Quiet`; cleanup-only shortcuts use `cleanup "<id>" -Quiet`.
- The shortcut embeds the repo path. If you move the repository, recreate shortcuts (`shortcut <id> -Force`).

## Backup and restore

- Data root: `%LOCALAPPDATA%\StayClosed` by default, or `STAYCLOSED_HOME` / `-DataRoot`.
- `apply` creates `backups\<yyyyMMdd-HHmmss-fff>-<profileId>\backup.json` plus `files\` for moved Startup items, **only when it changes something**.
- Backups record enough to reverse each changed rule (registry value/kind, Startup file path, task original state, service start value, AppX startup State).
- `restore <profile>` uses the latest active `backup.json` for that profile, or `-BackupPath <dir|json>`. On success the backup file is renamed to `backup.restored-<timestamp>.json` so it is no longer selected as "latest".
- A failed restore keeps the backup file; the results table shows which entry failed.
- `-DryRun` prints the plan and writes no files/backups.

## Admin requirements

| Rule | Admin? |
|---|---|
| `appx-startup-task` | no |
| `registry-run` under `HKCU:` | no |
| `registry-run` under `HKLM:` | yes |
| `startup-folder` scope `user` | no |
| `startup-folder` scope `common` | yes |
| `scheduled-task` | yes |
| `service` (`scm` or `registry`) | yes |

`apply`/`restore` only fail the admin preflight when a rule actually needs to change and requires admin. `-DryRun` works without elevation (some machine-level queries may report errors when not readable).

## Discovery

```powershell
.\stayclosed.ps1 discover -Hint Claude
```

Scans:

- `HKCU`/`HKLM` `Run` and `RunOnce` (including `WOW6432Node`),
- user/common Startup folders (resolving `.lnk` targets),
- scheduled tasks (name/path/actions),
- services (name/display name/path/description; packaged services under `WindowsApps` get `method: registry`),
- packaged app startup tasks under `HKCU\...\AppModel\SystemAppData`.

Output shows `Type`, `Name`, `State`, and `SuggestedRule` (compact JSON). Copy relevant objects into `autostart`, then review fields and add `id`/`description`. Discovery is read-only and does not apply anything.

## Minimal template

See [profiles/example-profile.json](../profiles/example-profile.json) for a full template and [presets/claude-desktop.json](../presets/claude-desktop.json) for a real, tested profile.
