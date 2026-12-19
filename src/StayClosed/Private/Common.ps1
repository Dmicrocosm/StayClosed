# Shared helpers for StayClosed.

function Get-StayClosedRepoRoot {
    return $script:RepoRoot
}

function Get-StayClosedDataRoot {
    $root = $env:STAYCLOSED_HOME
    if ([string]::IsNullOrWhiteSpace($root)) {
        $base = $env:LOCALAPPDATA
        if ([string]::IsNullOrWhiteSpace($base)) {
            $base = Join-Path $env:USERPROFILE 'AppData\Local'
        }
        $root = Join-Path $base 'StayClosed'
    }
    return [Environment]::ExpandEnvironmentVariables($root)
}

function Ensure-StayClosedDirectory {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Get-StayClosedLogPath {
    return (Join-Path (Join-Path (Get-StayClosedDataRoot) 'logs') 'stayclosed.log')
}

function Write-StayClosedLog {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('DEBUG', 'INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )
    try {
        $logPath = Get-StayClosedLogPath
        Ensure-StayClosedDirectory -Path (Split-Path -Parent $logPath)
        $line = '[{0}] [{1}] [{2}] {3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $PID, $Message
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch {
        # Logging must never break the operation.
    }
}

function Test-StayClosedAdministrator {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Expand-StayClosedPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    return [Environment]::ExpandEnvironmentVariables($Path)
}

function Test-StayClosedWildcard {
    param(
        [string]$Value,
        [string[]]$Patterns
    )
    if ([string]::IsNullOrEmpty($Value) -or $null -eq $Patterns) { return $false }
    foreach ($pattern in @($Patterns)) {
        if ([string]::IsNullOrWhiteSpace($pattern)) { continue }
        $expanded = Expand-StayClosedPath $pattern
        if ($Value -like $expanded) { return $true }
    }
    return $false
}

function Read-StayClosedJsonFile {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "JSON file not found: $Path"
    }
    try {
        $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
        return ($raw | ConvertFrom-Json)
    } catch {
        throw "Failed to parse JSON file '$Path': $($_.Exception.Message)"
    }
}

function Write-StayClosedJsonFile {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)]$Data
    )
    Ensure-StayClosedDirectory -Path (Split-Path -Parent $Path)
    $json = $Data | ConvertTo-Json -Depth 16
    $encoding = New-Object System.Text.UTF8Encoding -ArgumentList $false
    [System.IO.File]::WriteAllText($Path, $json, $encoding)
}

function Get-StayClosedStartupDirectory {
    param(
        [ValidateSet('user', 'common')]
        [string]$Scope = 'user'
    )
    if ($Scope -eq 'common') {
        $dir = [Environment]::GetFolderPath('CommonStartup')
    } else {
        $dir = [Environment]::GetFolderPath('Startup')
    }
    if ([string]::IsNullOrWhiteSpace($dir)) {
        throw "Unable to resolve the '$Scope' Startup folder."
    }
    return $dir
}

function Get-StayClosedServiceStartLabel {
    param([int]$Start)
    switch ($Start) {
        0 { return 'Boot (0)' }
        1 { return 'System (1)' }
        2 { return 'Automatic (2)' }
        3 { return 'Manual (3)' }
        4 { return 'Disabled (4)' }
        default { return "Unknown ($Start)" }
    }
}

function Test-StayClosedRegistryPathNeedsAdmin {
    param([Parameter(Mandatory)][string]$KeyPath)
    $expanded = Expand-StayClosedPath $KeyPath
    return -not ($expanded -match '^(HKCU:|HKEY_CURRENT_USER\\)')
}

function Get-StayClosedTimestamp {
    return (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
}

function Get-StayClosedSafeName {
    param([Parameter(Mandatory)][string]$Text)
    $safe = $Text -replace '[^A-Za-z0-9._-]', '_'
    if ([string]::IsNullOrWhiteSpace($safe)) { $safe = 'item' }
    return $safe
}
