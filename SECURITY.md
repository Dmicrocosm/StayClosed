# Security policy

## Supported versions

| Version | Supported |
|---|---|
| 0.1.x | yes |

## Reporting a vulnerability

Please **do not** open a public issue for security problems.

Use GitHub's private vulnerability reporting (Security → Report a vulnerability) on this repository, or contact the maintainer privately via the contact method on their GitHub profile. Include:

- Affected version/commit and Windows/PowerShell version.
- A minimal reproduction (profile + steps), if possible.
- Impact: what an attacker could do (e.g. arbitrary process termination when a crafted profile is applied, elevation boundary issue, path handling).
- Any suggested fix.

We aim to acknowledge reports within a few days and coordinate a fix/release. Credit is given unless you prefer otherwise.

## Scope and threat model

StayClosed is a local administrative tool. It has no network code, telemetry, auto-update or remote service. Its attack surface:

- **Profiles are policy.** A malicious/incorrect profile can target arbitrary processes (names/paths/command lines), services, scheduled tasks, Run values, Startup items or AppX startup tasks. `apply` / `restore` run with the privileges of the caller; machine-level rules require Administrator. Review profiles before applying, especially elevated. Presets shipped in `presets/` are maintained and tested; third-party profiles are not vetted.
- **Process cleanup** terminates matching processes. A bad rule (e.g. name-only `node.exe`) can kill unrelated work. Prefer `processNames + pathGlobs`; `launch` excludes baseline PIDs unless a rule opts in.
- **Registry/Startup moves** write/remove configured entries; backups exist but only cover StayClosed-managed entries.
- **Shortcuts** embed an absolute repo path and invoke PowerShell with `-ExecutionPolicy Bypass -File` on the repo's CLI. If an attacker can write to the repo, they already control the script execution path; protect the repo directory accordingly. Do not place the repo in a world-writable location for elevated use.
- **MSIX package files** are never edited, avoiding package integrity/signature issues.
- **No self-elevation**: machine-level operations require the user to launch an elevated shell explicitly.
- **Out of scope**: vulnerabilities in Windows/PowerShell, in managed third-party apps, or misuse on devices the user is not authorized to manage.

## Supply chain

- No runtime third-party modules; only built-in Windows PowerShell and Windows components.
- CI installs Pester from the PowerShell Gallery for tests; the test dependency is not shipped.
- Release artifacts are not code-signed yet; verify hashes/source before running elevated.

## Safety

See [docs/SAFETY.md](docs/SAFETY.md) for operational safety guidance.
