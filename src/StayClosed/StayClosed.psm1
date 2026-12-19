# StayClosed module loader.
# Windows-only (PowerShell 5.1+). The module deliberately has no external dependencies.

if ($env:OS -ne 'Windows_NT') {
    throw 'StayClosed supports Windows only (PowerShell 5.1+).'
}

$script:ModuleRoot = $PSScriptRoot
$script:RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

$privateFiles = @(
    'Common.ps1',
    'Profiles.ps1',
    'Processes.ps1',
    'Autostart.ps1',
    'Backups.ps1',
    'Launch.ps1',
    'Discovery.ps1',
    'Shortcut.ps1'
)

foreach ($file in $privateFiles) {
    $path = Join-Path (Join-Path $PSScriptRoot 'Private') $file
    if (-not (Test-Path -LiteralPath $path)) {
        throw "StayClosed module is missing required file: $path"
    }
    . $path
}

$publicRoot = Join-Path $PSScriptRoot 'Public'
if (Test-Path -LiteralPath $publicRoot) {
    Get-ChildItem -LiteralPath $publicRoot -Filter '*.ps1' -File | Sort-Object Name | ForEach-Object {
        . $_.FullName
    }
}

Export-ModuleMember -Function @(
    'Get-StayClosedProfile',
    'Get-StayClosedProfileList',
    'Get-StayClosedStatus',
    'Invoke-StayClosedApply',
    'Invoke-StayClosedRestore',
    'Invoke-StayClosedLaunch',
    'Invoke-StayClosedCleanup',
    'Get-StayClosedDiscovery',
    'New-StayClosedShortcut',
    'Test-StayClosedEnvironment'
)
