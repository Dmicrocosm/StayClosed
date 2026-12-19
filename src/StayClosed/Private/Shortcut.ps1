# Desktop / Start Menu launcher shortcut creation.

function Resolve-StayClosedShortcutDestination {
    param([string]$Destination)
    if ([string]::IsNullOrWhiteSpace($Destination)) { $Destination = 'Desktop' }
    if ($Destination -ieq 'Desktop') {
        $dir = [Environment]::GetFolderPath('Desktop')
    } elseif ($Destination -ieq 'StartMenu') {
        $dir = [Environment]::GetFolderPath('Programs')
    } else {
        $dir = Expand-StayClosedPath $Destination
    }
    if ([string]::IsNullOrWhiteSpace($dir)) {
        throw "Unable to resolve shortcut destination '$Destination'."
    }
    if (Test-Path -LiteralPath $dir -PathType Leaf) {
        throw "Shortcut destination is a file, not a directory: $dir"
    }
    Ensure-StayClosedDirectory -Path $dir
    return $dir
}

function Resolve-StayClosedShortcutIcon {
    param(
        [Parameter(Mandatory)]$Profile,
        [string]$Icon
    )
    $candidate = $Icon
    if ([string]::IsNullOrWhiteSpace($candidate) -and $Profile.shortcut -and $Profile.shortcut.icon) {
        $candidate = [string]$Profile.shortcut.icon
    }
    if ([string]::IsNullOrWhiteSpace($candidate)) {
        if ($Profile.launch -and ([string]$Profile.launch.type -eq 'path')) {
            $candidate = Expand-StayClosedPath ([string]$Profile.launch.path)
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($candidate)) {
        $expanded = Expand-StayClosedPath $candidate

        # Explicit "path,index" form (e.g. C:\Windows\System32\shell32.dll,3).
        if ($expanded -match '^(.+),(-?\d+)$') {
            $explicitPath = $Matches[1]
            $explicitIndex = $Matches[2]
            if (Test-Path -LiteralPath $explicitPath) {
                return "$explicitPath,$explicitIndex"
            }
        }

        if ($expanded -match '[*?]') {
            $found = @(Get-ChildItem -Path $expanded -ErrorAction SilentlyContinue | Select-Object -First 1)
            if ($found.Count -gt 0) { $expanded = $found[0].FullName }
        }
        if (Test-Path -LiteralPath $expanded) {
            if ($expanded -match '\.(ico|exe|dll)$') {
                return "$expanded,0"
            }
            return $expanded
        }
        Write-StayClosedLog -Message "Shortcut: icon '$candidate' not found; using PowerShell icon." -Level 'WARN'
    }

    return (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') + ',0'
}

function New-StayClosedShortcut {
    param(
        [Parameter(Mandatory)][string]$Profile,
        [string]$Destination = 'Desktop',
        [string]$Name = '',
        [string]$Icon = '',
        [switch]$CleanupOnly,
        [switch]$Force
    )

    $p = Get-StayClosedProfile -Id $Profile
    $dir = Resolve-StayClosedShortcutDestination -Destination $Destination
    if ([string]::IsNullOrWhiteSpace($Name)) {
        if ($CleanupOnly) {
            $Name = 'StayClosed - {0} (cleanup).lnk' -f $p.name
        } else {
            $Name = 'StayClosed - {0}.lnk' -f $p.name
        }
    }
    if ($Name -notlike '*.lnk') { $Name = "$Name.lnk" }

    $shortcutPath = Join-Path $dir $Name
    if ((Test-Path -LiteralPath $shortcutPath) -and -not $Force) {
        throw "Shortcut already exists: $shortcutPath (use -Force to overwrite)."
    }

    $cli = Join-Path (Get-StayClosedRepoRoot) 'stayclosed.ps1'
    if (-not (Test-Path -LiteralPath $cli)) {
        throw "CLI entry point not found: $cli"
    }
    $mode = if ($CleanupOnly) { 'cleanup' } else { 'launch' }
    $arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" {1} "{2}" -Quiet' -f $cli, $mode, $p.id
    $iconLocation = Resolve-StayClosedShortcutIcon -Profile $p -Icon $Icon
    $description = if ($p.shortcut -and $p.shortcut.description) {
        [string]$p.shortcut.description
    } elseif ($CleanupOnly) {
        "Clean up background leftovers for $($p.name)."
    } else {
        "Start $($p.name); stay closed and clean up after exit."
    }

    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $shortcut.Arguments = $arguments
    $shortcut.WorkingDirectory = Get-StayClosedRepoRoot
    $shortcut.IconLocation = $iconLocation
    $shortcut.Description = $description
    $shortcut.WindowStyle = 1
    $shortcut.Save()

    Write-StayClosedLog -Message "Shortcut: created '$shortcutPath' (mode=$mode, profile=$($p.id))." -Level 'INFO'
    return [pscustomobject]@{
        Path         = $shortcutPath
        ProfileId    = $p.id
        Mode         = $mode
        Arguments    = $arguments
        IconLocation = $iconLocation
    }
}
