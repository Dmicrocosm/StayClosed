# Process matching and cleanup helpers.

function Get-StayClosedCleanupConfig {
    param([Parameter(Mandatory)]$Profile)
    $cleanup = $Profile.cleanup
    $quiet = 10
    $startupTimeout = 60
    $poll = 2
    $services = @()
    $processes = @()
    if ($null -ne $cleanup) {
        if ($null -ne $cleanup.quietSeconds) { $quiet = [int]$cleanup.quietSeconds }
        if ($null -ne $cleanup.startupTimeoutSeconds) { $startupTimeout = [int]$cleanup.startupTimeoutSeconds }
        if ($null -ne $cleanup.pollSeconds) { $poll = [int]$cleanup.pollSeconds }
        $services = @($cleanup.services | Where-Object { $null -ne $_ })
        $processes = @($cleanup.processes | Where-Object { $null -ne $_ })
    }
    return [pscustomobject]@{
        QuietSeconds          = $quiet
        StartupTimeoutSeconds = $startupTimeout
        PollSeconds           = $poll
        Services              = $services
        Processes             = $processes
    }
}

function Get-StayClosedProcessSnapshot {
    $rows = @()
    $cim = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    foreach ($p in $cim) {
        $path = $p.ExecutablePath
        if ([string]::IsNullOrWhiteSpace($path)) {
            try {
                $gp = Get-Process -Id $p.ProcessId -ErrorAction Stop
                if ($gp.Path) { $path = $gp.Path }
            } catch { }
        }
        $name = [string]$p.Name
        $rows += [pscustomobject]@{
            ProcessId       = [int]$p.ProcessId
            ParentProcessId = [int]$p.ParentProcessId
            Name            = $name
            BaseName        = [System.IO.Path]::GetFileNameWithoutExtension($name)
            Path            = [string]$path
            CommandLine     = [string]$p.CommandLine
            CreationDate    = $p.CreationDate
        }
    }
    return $rows
}

function Test-StayClosedProcessRuleMatch {
    param(
        [Parameter(Mandatory)]$Process,
        [Parameter(Mandatory)]$Rule
    )
    $criteria = 0

    $names = @($Rule.processNames | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    if ($names.Count -gt 0) {
        $criteria++
        $nameMatch = $false
        foreach ($n in $names) {
            $candidate = [string]$n
            $candidateBase = [System.IO.Path]::GetFileNameWithoutExtension($candidate)
            if (($Process.BaseName -ieq $candidateBase) -or ($Process.Name -ieq $candidate) -or ($Process.Name -ieq "$candidateBase.exe")) {
                $nameMatch = $true
                break
            }
        }
        if (-not $nameMatch) { return $false }
    }

    $pathGlobs = @($Rule.pathGlobs | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    if ($pathGlobs.Count -gt 0) {
        $criteria++
        if (-not (Test-StayClosedWildcard -Value $Process.Path -Patterns $pathGlobs)) { return $false }
    }

    $cmdGlobs = @($Rule.commandLineGlobs | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    if ($cmdGlobs.Count -gt 0) {
        $criteria++
        if (-not (Test-StayClosedWildcard -Value $Process.CommandLine -Patterns $cmdGlobs)) { return $false }
    }

    return ($criteria -gt 0)
}

function Get-StayClosedMatchingProcesses {
    param(
        [Parameter(Mandatory)]$Rule,
        [Parameter(Mandatory)]$Snapshot,
        [int[]]$ExcludeIds = @()
    )
    $result = @()
    foreach ($p in @($Snapshot)) {
        if ($ExcludeIds -contains $p.ProcessId) { continue }
        if (Test-StayClosedProcessRuleMatch -Process $p -Rule $Rule) {
            $result += $p
        }
    }
    return $result
}

function Get-StayClosedAppProcesses {
    param([Parameter(Mandatory)]$Profile)
    $snapshot = Get-StayClosedProcessSnapshot
    return @(Get-StayClosedMatchingProcesses -Rule $Profile.app -Snapshot $snapshot)
}

function Get-StayClosedBaselineProcessIds {
    param([Parameter(Mandatory)]$Profile)
    $config = Get-StayClosedCleanupConfig -Profile $Profile
    if ($config.Processes.Count -eq 0) { return @() }
    $snapshot = Get-StayClosedProcessSnapshot
    $ids = @()
    foreach ($rule in $config.Processes) {
        foreach ($p in @(Get-StayClosedMatchingProcesses -Rule $rule -Snapshot $snapshot)) {
            $ids += $p.ProcessId
        }
    }
    return @($ids | Sort-Object -Unique)
}

function Get-StayClosedServiceSummary {
    param([Parameter(Mandatory)][string]$Name)
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $svc) {
        return [pscustomobject]@{
            Exists    = $false
            Name      = $Name
            Status    = 'NotFound'
            StartType = ''
        }
    }
    return [pscustomobject]@{
        Exists    = $true
        Name      = $svc.Name
        Status    = [string]$svc.Status
        StartType = [string]$svc.StartType
    }
}

function Stop-StayClosedServiceWork {
    param(
        [Parameter(Mandatory)][string]$Name,
        [int]$WaitSeconds = 15
    )
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $svc) {
        Write-StayClosedLog -Message "Cleanup: service '$Name' not found; skipping." -Level 'INFO'
        return [pscustomobject]@{
            Name      = $Name
            Action    = 'NotFound'
            Success   = $true
            Message   = 'Service not found.'
            StartType = ''
        }
    }
    if ($svc.Status -eq 'Stopped') {
        Write-StayClosedLog -Message "Cleanup: service '$Name' already stopped." -Level 'INFO'
        return [pscustomobject]@{
            Name      = $Name
            Action    = 'AlreadyStopped'
            Success   = $true
            Message   = 'Service already stopped.'
            StartType = [string]$svc.StartType
        }
    }

    Write-StayClosedLog -Message "Cleanup: stopping service '$Name' (was $($svc.Status))..." -Level 'INFO'
    $errorMessage = ''
    try {
        Stop-Service -Name $Name -Force -ErrorAction Stop
    } catch {
        $errorMessage = $_.Exception.Message
        Write-StayClosedLog -Message "Cleanup: Stop-Service '$Name' failed: $errorMessage" -Level 'WARN'
    }

    for ($i = 0; $i -lt $WaitSeconds; $i++) {
        Start-Sleep -Seconds 1
        $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
        if ($null -eq $svc -or $svc.Status -eq 'Stopped') { break }
    }
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    $stopped = ($null -eq $svc -or $svc.Status -eq 'Stopped')
    if ($stopped) {
        Write-StayClosedLog -Message "Cleanup: service '$Name' stopped." -Level 'INFO'
        return [pscustomobject]@{
            Name      = $Name
            Action    = 'Stopped'
            Success   = $true
            Message   = 'Service stopped.'
            StartType = if ($svc) { [string]$svc.StartType } else { '' }
        }
    }

    Write-StayClosedLog -Message "Cleanup: service '$Name' is still $($svc.Status)." -Level 'ERROR'
    return [pscustomobject]@{
        Name      = $Name
        Action    = 'Failed'
        Success   = $false
        Message   = if ($errorMessage) { $errorMessage } else { "Service is still $($svc.Status)." }
        StartType = [string]$svc.StartType
    }
}

function Invoke-StayClosedCleanupWork {
    param(
        [Parameter(Mandatory)]$Profile,
        [int[]]$BaselineProcessIds = @()
    )

    $config = Get-StayClosedCleanupConfig -Profile $Profile
    $serviceResults = @()
    $processResults = @()

    foreach ($svcConfig in @($config.Services)) {
        if ($null -ne $svcConfig.stop -and $svcConfig.stop -eq $false) { continue }
        $wait = 15
        if ($null -ne $svcConfig.waitSeconds) { $wait = [int]$svcConfig.waitSeconds }
        $serviceResults += Stop-StayClosedServiceWork -Name ([string]$svcConfig.name) -WaitSeconds $wait
    }

    if ($config.Processes.Count -gt 0) {
        $snapshot = Get-StayClosedProcessSnapshot
        foreach ($rule in @($config.Processes)) {
            $matches = @(Get-StayClosedMatchingProcesses -Rule $rule -Snapshot $snapshot)
            $includeBaseline = ($null -ne $rule.includeBaseline -and $rule.includeBaseline -eq $true)
            foreach ($proc in $matches) {
                if (-not $includeBaseline -and ($BaselineProcessIds -contains $proc.ProcessId)) { continue }
                $ruleId = if ($rule.id) { [string]$rule.id } else { 'process' }
                try {
                    Write-StayClosedLog -Message ("Cleanup: stopping process {0} PID={1} ({2})" -f $proc.Name, $proc.ProcessId, $proc.Path) -Level 'INFO'
                    Stop-Process -Id $proc.ProcessId -Force -ErrorAction Stop
                    $processResults += [pscustomobject]@{
                        RuleId    = $ruleId
                        ProcessId = $proc.ProcessId
                        Name      = $proc.Name
                        Action    = 'Stopped'
                        Success   = $true
                        Message   = ''
                    }
                } catch {
                    Write-StayClosedLog -Message ("Cleanup: failed to stop PID {0}: {1}" -f $proc.ProcessId, $_.Exception.Message) -Level 'WARN'
                    $processResults += [pscustomobject]@{
                        RuleId    = $ruleId
                        ProcessId = $proc.ProcessId
                        Name      = $proc.Name
                        Action    = 'Failed'
                        Success   = $false
                        Message   = $_.Exception.Message
                    }
                }
            }
        }
    }

    $success = $true
    foreach ($r in @($serviceResults + $processResults)) {
        if ($r.Success -eq $false) { $success = $false }
    }

    return [pscustomobject]@{
        Success   = $success
        Timestamp = (Get-Date).ToString('o')
        Services  = @($serviceResults)
        Processes = @($processResults)
    }
}
