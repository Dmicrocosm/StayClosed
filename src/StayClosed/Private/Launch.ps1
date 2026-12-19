# Launch wrapper: start the app, wait for a real exit, then clean up.

function Start-StayClosedTargetApp {
    param([Parameter(Mandatory)]$Profile)
    if ($null -eq $Profile.launch) {
        throw "Profile '$($Profile.id)' has no launch section, so it cannot be launched by StayClosed."
    }
    $type = [string]$Profile.launch.type
    if ($type -eq 'appx') {
        $target = 'shell:AppsFolder\{0}' -f [string]$Profile.launch.appId
        Write-StayClosedLog -Message "Launch: Start-Process '$target'" -Level 'INFO'
        Start-Process -FilePath $target -ErrorAction Stop
        return
    }
    if ($type -eq 'path') {
        $path = Expand-StayClosedPath ([string]$Profile.launch.path)
        if (-not (Test-Path -LiteralPath $path)) {
            throw "Launch path does not exist: $path"
        }
        $args = @()
        if ($Profile.launch.arguments) { $args = @([string]$Profile.launch.arguments) }
        $workDir = if ($Profile.launch.workingDirectory) { Expand-StayClosedPath ([string]$Profile.launch.workingDirectory) } else { Split-Path -Parent $path }
        Write-StayClosedLog -Message "Launch: Start-Process '$path' $($args -join ' ')" -Level 'INFO'
        if ($args.Count -gt 0) {
            Start-Process -FilePath $path -ArgumentList $args -WorkingDirectory $workDir -ErrorAction Stop
        } else {
            Start-Process -FilePath $path -WorkingDirectory $workDir -ErrorAction Stop
        }
        return
    }
    throw "Unsupported launch type '$type'."
}

function Invoke-StayClosedLaunchWork {
    param([Parameter(Mandatory)]$Profile)

    $config = Get-StayClosedCleanupConfig -Profile $Profile
    $poll = [Math]::Max(1, [int]$config.PollSeconds)
    $baseline = @(Get-StayClosedBaselineProcessIds -Profile $Profile)

    $existing = @(Get-StayClosedAppProcesses -Profile $Profile)
    $launched = $false
    $attached = $false
    if ($existing.Count -gt 0) {
        $attached = $true
        Write-StayClosedLog -Message ("Launch: '{0}' already running (PIDs: {1}); attaching." -f $Profile.id, (($existing | ForEach-Object { $_.ProcessId }) -join ',')) -Level 'INFO'
    } else {
        Write-StayClosedLog -Message ("Launch: starting '{0}'..." -f $Profile.id) -Level 'INFO'
        Start-StayClosedTargetApp -Profile $Profile
        $launched = $true
    }

    $seen = ($existing.Count -gt 0)
    $waited = 0
    if (-not $seen) {
        while ($waited -lt [int]$config.StartupTimeoutSeconds) {
            Start-Sleep -Seconds $poll
            $waited += $poll
            $apps = @(Get-StayClosedAppProcesses -Profile $Profile)
            if ($apps.Count -gt 0) {
                $seen = $true
                Write-StayClosedLog -Message ("Launch: app detected after {0}s (PIDs: {1})." -f $waited, (($apps | ForEach-Object { $_.ProcessId }) -join ',')) -Level 'INFO'
                break
            }
        }
    }
    if (-not $seen) {
        $message = "App not detected within $($config.StartupTimeoutSeconds) seconds; no cleanup performed."
        Write-StayClosedLog -Message "Launch: $message" -Level 'WARN'
        return [pscustomobject]@{
            Success        = $false
            Reason         = 'AppNotFound'
            Launched       = $launched
            Attached       = $attached
            Message        = $message
            Cleanup        = $null
            StartedAt      = (Get-Date).ToString('o')
            EndedAt        = (Get-Date).ToString('o')
            DurationSeconds = 0
        }
    }

    $startedAt = Get-Date
    $zeroSince = $null
    $lastCount = -1
    while ($true) {
        Start-Sleep -Seconds $poll
        $apps = @(Get-StayClosedAppProcesses -Profile $Profile)
        $count = $apps.Count
        if ($count -ne $lastCount) {
            Write-StayClosedLog -Message ("Launch: app process count = {0}" -f $count) -Level 'INFO'
            $lastCount = $count
        }
        if ($count -gt 0) {
            $zeroSince = $null
            continue
        }
        if ($null -eq $zeroSince) {
            $zeroSince = Get-Date
            Write-StayClosedLog -Message ("Launch: app processes are gone; waiting {0}s quiet period before cleanup..." -f $config.QuietSeconds) -Level 'INFO'
            continue
        }
        $quietFor = ((Get-Date) - $zeroSince).TotalSeconds
        if ($quietFor -ge $config.QuietSeconds) {
            $recheck = @(Get-StayClosedAppProcesses -Profile $Profile)
            if ($recheck.Count -gt 0) {
                Write-StayClosedLog -Message 'Launch: app reappeared during quiet period; continuing to watch.' -Level 'INFO'
                $zeroSince = $null
                $lastCount = $recheck.Count
                continue
            }
            Write-StayClosedLog -Message ("Launch: exit confirmed after {0:N1}s quiet period; starting cleanup." -f $quietFor) -Level 'INFO'
            break
        }
    }

    $cleanup = Invoke-StayClosedCleanupWork -Profile $Profile -BaselineProcessIds $baseline
    $endedAt = Get-Date
    Write-StayClosedLog -Message ("Launch: session finished; cleanup success={0}; duration={1:N1}s." -f $cleanup.Success, ($endedAt - $startedAt).TotalSeconds) -Level 'INFO'

    return [pscustomobject]@{
        Success         = $cleanup.Success
        Reason          = if ($cleanup.Success) { 'CleanupDone' } else { 'CleanupFailed' }
        Launched        = $launched
        Attached        = $attached
        Message         = if ($cleanup.Success) { 'Cleanup completed.' } else { 'Cleanup finished with failures.' }
        Cleanup         = $cleanup
        StartedAt       = $startedAt.ToString('o')
        EndedAt         = $endedAt.ToString('o')
        DurationSeconds = [Math]::Round(($endedAt - $startedAt).TotalSeconds, 1)
    }
}

function Invoke-StayClosedCleanupWorkCommand {
    param(
        [Parameter(Mandatory)]$Profile,
        [switch]$Force
    )
    $apps = @(Get-StayClosedAppProcesses -Profile $Profile)
    if ($apps.Count -gt 0 -and -not $Force) {
        throw "App '$($Profile.name)' is still running ($($apps.Count) process(es)). Exit it first, or pass -Force."
    }
    if ($apps.Count -gt 0) {
        Write-StayClosedLog -Message ("Cleanup: -Force used while '{0}' is still running ({1} process(es))." -f $Profile.id, $apps.Count) -Level 'WARN'
    }
    $cleanup = Invoke-StayClosedCleanupWork -Profile $Profile -BaselineProcessIds @()
    return [pscustomobject]@{
        Success         = $cleanup.Success
        Forced          = [bool]$Force
        AppProcessCount = $apps.Count
        Cleanup         = $cleanup
    }
}
