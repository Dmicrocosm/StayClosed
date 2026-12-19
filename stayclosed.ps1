<#
.SYNOPSIS
  StayClosed - keep selected Windows apps from auto-starting and clean up
  background leftovers after they exit.

.DESCRIPTION
  CLI entry point. Run with -Command help for usage.

  Profiles live in presets\ (shipped) and profiles\ (yours). Apply requires
  Administrator only when a profile contains machine-level rules (services,
  scheduled tasks, HKLM Run keys, Common Startup folder).

.PARAMETER Command
  list | discover | status | apply | restore | launch | cleanup | shortcut | doctor | help

.PARAMETER Profile
  Profile id (e.g. claude-desktop) or path to a profile JSON file.

.EXAMPLE
  .\stayclosed.ps1 list
  .\stayclosed.ps1 status claude-desktop
  .\stayclosed.ps1 discover -Hint Claude
  .\stayclosed.ps1 apply claude-desktop -DryRun
  .\stayclosed.ps1 shortcut claude-desktop -Destination Desktop
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Command = 'help',

    [Parameter(Position = 1)]
    [string]$Profile = '',

    [string]$Hint = '',
    [switch]$DryRun,
    [switch]$Quiet,
    [switch]$Force,
    [switch]$CleanupOnly,
    [string]$Destination = 'Desktop',
    [string]$Name = '',
    [string]$Icon = '',
    [string]$BackupPath = '',
    [string]$DataRoot = ''
)

$ErrorActionPreference = 'Stop'

if (-not [string]::IsNullOrWhiteSpace($DataRoot)) {
    $env:STAYCLOSED_HOME = $DataRoot
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$manifestPath = Join-Path $scriptDir 'src\StayClosed\StayClosed.psd1'
if (-not (Test-Path -LiteralPath $manifestPath)) {
    Write-Host "ERROR: StayClosed module not found at '$manifestPath'." -ForegroundColor Red
    exit 2
}

function Write-CliLog {
    param([string]$Message, [string]$Level = 'ERROR')
    try {
        $root = $env:STAYCLOSED_HOME
        if ([string]::IsNullOrWhiteSpace($root)) {
            $base = $env:LOCALAPPDATA
            if ([string]::IsNullOrWhiteSpace($base)) { $base = Join-Path $env:USERPROFILE 'AppData\Local' }
            $root = Join-Path $base 'StayClosed'
        }
        $root = [Environment]::ExpandEnvironmentVariables($root)
        $logDir = Join-Path $root 'logs'
        if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        $line = '[{0}] [{1}] [cli:{2}] {3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $PID, $Message
        Add-Content -LiteralPath (Join-Path $logDir 'stayclosed.log') -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch { }
}

function Show-Table {
    param(
        $Data,
        [string[]]$Properties = @()
    )
    if ($Quiet -or $null -eq $Data) { return }
    $rows = @($Data)
    if ($rows.Count -eq 0) { return }
    if ($Properties.Count -gt 0) {
        $text = ($rows | Format-Table -Property $Properties -AutoSize | Out-String -Width 260)
    } else {
        $text = ($rows | Format-Table -AutoSize | Out-String -Width 260)
    }
    Write-Host $text.TrimEnd()
}

function Show-Help {
    @'
StayClosed 0.1.0 - launch clean. exit clean.

USAGE
  powershell -ExecutionPolicy Bypass -File .\stayclosed.ps1 <command> [profile] [options]

COMMANDS
  list                         List available profiles (presets + profiles)
  discover -Hint <text>        Read-only scan of auto-start entries matching text
  status <profile>             Show auto-start state, app processes and cleanup targets
  apply <profile> [-DryRun]    Disable configured auto-start entries (backup first)
  restore <profile>            Restore the latest backup (or -BackupPath <dir|json>)
  launch <profile>             Start the app, wait for a real exit, then clean up
  cleanup <profile> [-Force]   Clean up leftovers now (refuses if the app is running)
  shortcut <profile>           Create a launcher shortcut (Desktop by default)
  doctor                       Check the environment and profiles
  help                         Show this help

COMMON OPTIONS
  -Quiet                       Suppress normal console output (logs still written)
  -Force                       Overwrite a shortcut / allow cleanup while app is running
  -CleanupOnly                 Used with shortcut: create a cleanup-only shortcut
  -Destination <path>          Shortcut destination: Desktop (default), StartMenu, or a folder
  -Name <name>                 Shortcut file name
  -Icon <path>                 Override shortcut icon (path or path,index)
  -BackupPath <dir|json>       Use a specific backup for restore
  -DataRoot <path>             Override the data folder (default %LOCALAPPDATA%\StayClosed)

EXAMPLES
  .\stayclosed.ps1 list
  .\stayclosed.ps1 status claude-desktop
  .\stayclosed.ps1 discover -Hint Claude
  .\stayclosed.ps1 apply claude-desktop -DryRun
  .\stayclosed.ps1 apply claude-desktop            # elevated when profile has machine rules
  .\stayclosed.ps1 shortcut claude-desktop -Destination Desktop
  .\stayclosed.ps1 cleanup claude-desktop
  .\stayclosed.ps1 restore claude-desktop

SAFETY
  - Apply backs up every changed setting under %LOCALAPPDATA%\StayClosed\backups.
  - StayClosed does not install a resident daemon. Only `launch` runs a hidden
    watcher while the target app is open; it exits after cleanup.
  - Closing an app's window is not always the same as exiting it (Claude, for
    example, hides to the tray). Use the app's real Quit action.
  - The Claude preset uses Start=3 (Manual), never Start=4 (Disabled): Disabled
    can prevent Claude Desktop from opening.
'@ | Write-Host
}

try {
    Import-Module $manifestPath -Force -ErrorAction Stop
} catch {
    Write-Host "ERROR: failed to load StayClosed module: $($_.Exception.Message)" -ForegroundColor Red
    exit 2
}

$cmd = ($Command + '').Trim().ToLowerInvariant()

function Require-Profile {
    if ([string]::IsNullOrWhiteSpace($Profile)) {
        throw "A profile is required for '$cmd'. Try: .\stayclosed.ps1 list"
    }
}

try {
    switch ($cmd) {
        'help' {
            Show-Help
            exit 0
        }
        'list' {
            $profiles = @(Get-StayClosedProfileList)
            if (-not $Quiet) {
                if ($profiles.Count -eq 0) {
                    Write-Host 'No profiles found. See profiles\README.md.'
                } else {
                    $rows = @($profiles | ForEach-Object {
                        [pscustomobject]@{
                            Id        = $_.id
                            Name      = $_.name
                            Autostart = @($_.autostart | Where-Object { $null -ne $_ }).Count
                            Cleanup   = (@($_.cleanup.services | Where-Object { $null -ne $_ }).Count + @($_.cleanup.processes | Where-Object { $null -ne $_ }).Count)
                            Source    = $_.SourcePath
                        }
                    })
                    Show-Table -Data $rows -Properties @('Id', 'Name', 'Autostart', 'Cleanup', 'Source')
                }
            }
            exit 0
        }
        'discover' {
            $found = @(Get-StayClosedDiscovery -Hint $Hint)
            if (-not $Quiet) {
                if ($found.Count -eq 0) {
                    Write-Host "No auto-start candidates matched '$Hint'."
                } else {
                    $rows = @($found | ForEach-Object {
                        [pscustomobject]@{
                            Type          = $_.Type
                            Name          = $_.Name
                            State         = $_.State
                            SuggestedRule = $_.SuggestedRule
                        }
                    })
                    Show-Table -Data $rows -Properties @('Type', 'Name', 'State', 'SuggestedRule')
                    Write-Host ''
                    Write-Host ("{0} candidate(s). Copy useful 'SuggestedRule' objects into a profile under profiles\." -f $found.Count)
                }
            }
            exit 0
        }
        'status' {
            Require-Profile
            $st = Get-StayClosedStatus -Profile $Profile
            if (-not $Quiet) {
                $appState = if ($st.AppRunning) { 'running' } else { 'not running' }
                Write-Host ("Profile: {0} ({1})" -f $st.Profile.name, $st.Profile.id)
                Write-Host ("App: {0} ({1} process(es))" -f $appState, $st.AppProcesses.Count)
                Write-Host ''
                Write-Host 'Auto-start:'
                if ($st.Autostart.Count -eq 0) {
                    Write-Host '  (no rules)'
                } else {
                    $ruleRows = @($st.Autostart | ForEach-Object {
                        [pscustomobject]@{
                            RuleId  = $_.RuleId
                            Type    = $_.Type
                            Current = $_.Current
                            Target  = $_.Target
                            OK      = $_.Ok
                            Note    = $_.Message
                        }
                    })
                    Show-Table -Data $ruleRows -Properties @('RuleId', 'Type', 'Current', 'Target', 'OK', 'Note')
                }
                Write-Host ''
                Write-Host 'Cleanup services:'
                if ($st.CleanupServices.Count -eq 0) {
                    Write-Host '  (none)'
                } else {
                    Show-Table -Data $st.CleanupServices -Properties @('Name', 'Exists', 'Status', 'StartType')
                }
                Write-Host ''
                Write-Host 'Cleanup processes currently matching:'
                if ($st.CleanupProcesses.Count -eq 0) {
                    Write-Host '  (none)'
                } else {
                    $procRows = @($st.CleanupProcesses | Select-Object -Unique ProcessId | ForEach-Object {
                        [pscustomobject]@{ ProcessId = $_.ProcessId; Name = $_.Name; Path = $_.Path }
                    })
                    Show-Table -Data $procRows -Properties @('ProcessId', 'Name', 'Path')
                }
            }
            exit 0
        }
        'apply' {
            Require-Profile
            $result = Invoke-StayClosedApply -Profile $Profile -DryRun:$DryRun
            if (-not $Quiet) {
                Write-Host ("Profile: {0} ({1}); dryRun={2}" -f $result.ProfileName, $result.ProfileId, $result.DryRun)
                Show-Table -Data $result.Results -Properties @('RuleId', 'Type', 'Status', 'Current', 'Target', 'Message')
                if ($result.PSObject.Properties['BackupDir'] -and $result.BackupDir) {
                    Write-Host ("Backup: {0}" -f $result.BackupDir)
                }
                Write-Host ("Summary: changed={0}; success={1}" -f $result.Changed, $result.Success)
            }
            if ($result.Success) { exit 0 } else { exit 1 }
        }
        'restore' {
            Require-Profile
            $result = Invoke-StayClosedRestore -Profile $Profile -BackupPath $BackupPath
            if (-not $Quiet) {
                Write-Host ("Profile: {0} ({1})" -f $result.ProfileName, $result.ProfileId)
                Write-Host ("Restoring: {0}" -f $result.BackupFile)
                Show-Table -Data $result.Results -Properties @('RuleId', 'Type', 'Status', 'Message')
                Write-Host ("Summary: success={0}" -f $result.Success)
            }
            if ($result.Success) { exit 0 } else { exit 1 }
        }
        'launch' {
            Require-Profile
            if (-not $Quiet) {
                Write-Host ("Starting '{0}' and waiting for it to exit. Close it with its real Quit action; cleanup runs after a quiet period." -f $Profile)
            }
            $result = Invoke-StayClosedLaunch -Profile $Profile
            if (-not $Quiet) {
                if ($result.Reason -eq 'AppNotFound') {
                    Write-Host ("WARN: {0}" -f $result.Message)
                } else {
                    Write-Host ("Done: {0} (duration {1}s)" -f $result.Message, $result.DurationSeconds)
                    if ($result.Cleanup) {
                        if ($result.Cleanup.Services.Count -gt 0) {
                            Show-Table -Data $result.Cleanup.Services -Properties @('Name', 'Action', 'Success', 'Message')
                        }
                        if ($result.Cleanup.Processes.Count -gt 0) {
                            Show-Table -Data $result.Cleanup.Processes -Properties @('RuleId', 'ProcessId', 'Name', 'Action', 'Success')
                        }
                    }
                }
            }
            if ($result.Success) { exit 0 } else { exit 1 }
        }
        'cleanup' {
            Require-Profile
            $result = Invoke-StayClosedCleanup -Profile $Profile -Force:$Force
            if (-not $Quiet) {
                Write-Host ("Cleanup for '{0}': appProcesses={1}; success={2}" -f $Profile, $result.AppProcessCount, $result.Success)
                if ($result.Cleanup.Services.Count -gt 0) {
                    Show-Table -Data $result.Cleanup.Services -Properties @('Name', 'Action', 'Success', 'Message')
                }
                if ($result.Cleanup.Processes.Count -gt 0) {
                    Show-Table -Data $result.Cleanup.Processes -Properties @('RuleId', 'ProcessId', 'Name', 'Action', 'Success')
                }
                if ($result.Cleanup.Services.Count -eq 0 -and $result.Cleanup.Processes.Count -eq 0) {
                    Write-Host 'Nothing to clean.'
                }
            }
            if ($result.Success) { exit 0 } else { exit 1 }
        }
        'shortcut' {
            Require-Profile
            $result = New-StayClosedShortcut -Profile $Profile -Destination $Destination -Name $Name -Icon $Icon -CleanupOnly:$CleanupOnly -Force:$Force
            if (-not $Quiet) {
                Write-Host ("Created shortcut: {0}" -f $result.Path)
                Write-Host ("Mode: {0}; profile: {1}" -f $result.Mode, $result.ProfileId)
            }
            exit 0
        }
        'doctor' {
            $report = Test-StayClosedEnvironment
            if (-not $Quiet) {
                Show-Table -Data $report.Checks -Properties @('Name', 'Required', 'Ok', 'Detail')
                Write-Host ("Repo: {0}" -f $report.RepoRoot)
                Write-Host ("Data: {0}" -f $report.DataRoot)
                Write-Host ("Summary: success={0}; admin={1}" -f $report.Success, $report.IsAdmin)
            }
            if ($report.Success) { exit 0 } else { exit 1 }
        }
        default {
            Write-Host "Unknown command '$Command'." -ForegroundColor Red
            Write-Host ''
            Show-Help
            exit 2
        }
    }
} catch {
    $msg = $_.Exception.Message
    Write-CliLog -Message ("Command '{0}' failed: {1}" -f $cmd, $msg) -Level 'ERROR'
    if (-not $Quiet) {
        Write-Host ("ERROR: {0}" -f $msg) -ForegroundColor Red
    }
    exit 1
}
