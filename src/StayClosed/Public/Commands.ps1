# Public high-level commands used by the CLI and by scripts.

function Get-StayClosedStatus {
    param([Parameter(Mandatory)][string]$Profile)

    $p = Get-StayClosedProfile -Id $Profile
    $apps = @(Get-StayClosedAppProcesses -Profile $p)

    $rules = @()
    foreach ($rule in @($p.autostart)) {
        if ($null -eq $rule) { continue }
        try {
            $rules += Get-StayClosedRuleState -Rule $rule
        } catch {
            $rules += [pscustomobject]@{
                RuleId      = [string]$rule.id
                Type        = [string]$rule.type
                Description = [string]$rule.description
                Current     = 'error'
                Target      = ''
                Ok          = $false
                Skipped     = $false
                Backup      = $null
                Message     = $_.Exception.Message
            }
        }
    }

    $config = Get-StayClosedCleanupConfig -Profile $p
    $services = @()
    foreach ($svc in @($config.Services)) {
        $services += Get-StayClosedServiceSummary -Name ([string]$svc.name)
    }

    $snapshot = Get-StayClosedProcessSnapshot
    $cleanupProcesses = @()
    foreach ($rule in @($config.Processes)) {
        $cleanupProcesses += @(Get-StayClosedMatchingProcesses -Rule $rule -Snapshot $snapshot)
    }

    return [pscustomobject]@{
        Profile          = $p
        AppRunning       = ($apps.Count -gt 0)
        AppProcesses     = @($apps)
        Autostart        = @($rules)
        AllAutostartOk   = (@($rules | Where-Object { -not $_.Ok }).Count -eq 0)
        CleanupServices  = @($services)
        CleanupProcesses = @($cleanupProcesses)
    }
}

function Invoke-StayClosedApply {
    param(
        [Parameter(Mandatory)][string]$Profile,
        [switch]$DryRun
    )

    $p = Get-StayClosedProfile -Id $Profile
    $entries = @()
    foreach ($rule in @($p.autostart)) {
        if ($null -eq $rule) { continue }
        try {
            $state = Get-StayClosedRuleState -Rule $rule
            $entries += [pscustomobject]@{ Rule = $rule; State = $state; Error = $false; ErrorMessage = '' }
        } catch {
            $entries += [pscustomobject]@{ Rule = $rule; State = $null; Error = $true; ErrorMessage = $_.Exception.Message }
        }
    }

    $errorEntries = @($entries | Where-Object { $_.Error })
    if ($errorEntries.Count -gt 0) {
        $messages = @($errorEntries | ForEach-Object { "$($_.Rule.id): $($_.ErrorMessage)" }) -join '; '
        throw "Failed to inspect autostart rule(s): $messages No changes were made."
    }

    $pending = @($entries | Where-Object { (-not $_.State.Ok) -and (-not $_.State.Skipped) })
    $results = @()

    if ($pending.Count -eq 0) {
        foreach ($entry in $entries) {
            $status = if ($entry.State.Skipped) { 'SKIPPED' } else { 'OK' }
            $message = if ($entry.State.Message) { $entry.State.Message } else { '' }
            $results += [pscustomobject]@{
                RuleId = $entry.State.RuleId
                Type   = $entry.State.Type
                Status = $status
                Current = $entry.State.Current
                Target = $entry.State.Target
                Message = $message
            }
        }
        Write-StayClosedLog -Message "Apply: '$($p.id)' already compliant; no changes." -Level 'INFO'
        return [pscustomobject]@{
            ProfileId = $p.id
            ProfileName = $p.name
            DryRun    = [bool]$DryRun
            Success   = $true
            Changed   = 0
            BackupDir = $null
            Results   = @($results)
        }
    }

    $adminNeeded = @($pending | Where-Object { Test-StayClosedRuleRequiresAdmin -Rule $_.Rule })
    if (-not $DryRun -and $adminNeeded.Count -gt 0 -and -not (Test-StayClosedAdministrator)) {
        $ruleList = @($adminNeeded | ForEach-Object { $_.Rule.id }) -join ', '
        throw "Administrator privileges are required for rule(s): $ruleList. Re-run from an elevated PowerShell."
    }

    if ($DryRun) {
        foreach ($entry in $entries) {
            if ($entry.State.Skipped -or $entry.State.Ok) {
                $status = if ($entry.State.Skipped) { 'SKIPPED' } else { 'OK' }
                $message = if ($entry.State.Message) { $entry.State.Message } else { '' }
            } else {
                $status = 'WOULD APPLY'
                $message = if ($entry.State.Message) { $entry.State.Message } else { '' }
            }
            $results += [pscustomobject]@{
                RuleId  = $entry.State.RuleId
                Type    = $entry.State.Type
                Status  = $status
                Current = $entry.State.Current
                Target  = $entry.State.Target
                Message = $message
            }
        }
        Write-StayClosedLog -Message "Apply: dry run for '$($p.id)'; pending=$($pending.Count)." -Level 'INFO'
        return [pscustomobject]@{
            ProfileId = $p.id
            ProfileName = $p.name
            DryRun    = $true
            Success   = $true
            Changed   = 0
            BackupDir = $null
            Results   = @($results)
        }
    }

    $backupDir = New-StayClosedBackupDirectory -ProfileId $p.id
    $backupEntries = @()
    $success = $true
    $applied = 0

    foreach ($entry in $entries) {
        if ($entry.State.Skipped -or $entry.State.Ok) {
            $status = if ($entry.State.Skipped) { 'SKIPPED' } else { 'OK' }
            $message = if ($entry.State.Message) { $entry.State.Message } else { '' }
            $results += [pscustomobject]@{
                RuleId  = $entry.State.RuleId
                Type    = $entry.State.Type
                Status  = $status
                Current = $entry.State.Current
                Target  = $entry.State.Target
                Message = $message
            }
            continue
        }

        try {
            $backupEntry = Invoke-StayClosedRuleApply -Rule $entry.Rule -State $entry.State -BackupDir $backupDir
            if ($null -ne $backupEntry) {
                $backupEntries += $backupEntry
                $applied++
                $status = 'APPLIED'
            } else {
                $status = 'OK'
            }
            $results += [pscustomobject]@{
                RuleId  = $entry.State.RuleId
                Type    = $entry.State.Type
                Status  = $status
                Current = $entry.State.Current
                Target  = $entry.State.Target
                Message = if ($entry.State.Message) { $entry.State.Message } else { '' }
            }
        } catch {
            $success = $false
            Write-StayClosedLog -Message "Apply: rule '$($entry.State.RuleId)' failed: $($_.Exception.Message)" -Level 'ERROR'
            $results += [pscustomobject]@{
                RuleId  = $entry.State.RuleId
                Type    = $entry.State.Type
                Status  = 'FAILED'
                Current = $entry.State.Current
                Target  = $entry.State.Target
                Message = $_.Exception.Message
            }
        }
    }

    $backupFile = $null
    if ($backupEntries.Count -gt 0) {
        $backupData = [pscustomobject]@{
            version     = 1
            profileId   = $p.id
            profileName = $p.name
            createdAt   = (Get-Date).ToString('o')
            machine     = $env:COMPUTERNAME
            user        = $env:USERNAME
            rules       = @($backupEntries)
        }
        try {
            $backupFile = Save-StayClosedBackup -BackupDir $backupDir -Data $backupData
            Write-StayClosedLog -Message "Apply: backup saved to '$backupFile'." -Level 'INFO'
        } catch {
            $success = $false
            Write-StayClosedLog -Message "Apply: failed to save backup: $($_.Exception.Message)" -Level 'ERROR'
        }
    }

    Write-StayClosedLog -Message ("Apply: '{0}' finished; applied={1}; success={2}." -f $p.id, $applied, $success) -Level 'INFO'
    return [pscustomobject]@{
        ProfileId   = $p.id
        ProfileName = $p.name
        DryRun      = $false
        Success     = $success
        Changed     = $applied
        BackupDir   = $backupDir
        BackupFile  = $backupFile
        Results     = @($results)
    }
}

function Invoke-StayClosedRestore {
    param(
        [Parameter(Mandatory)][string]$Profile,
        [string]$BackupPath = ''
    )

    $p = Get-StayClosedProfile -Id $Profile
    $backup = Get-StayClosedBackup -ProfileId $p.id -BackupPath $BackupPath
    $entries = @($backup.Data.rules | Where-Object { $null -ne $_ })

    $adminNeeded = @($entries | Where-Object { Test-StayClosedBackupEntryRequiresAdmin -Entry $_ })
    if ($adminNeeded.Count -gt 0 -and -not (Test-StayClosedAdministrator)) {
        $types = @($adminNeeded | ForEach-Object { $_.type }) -join ', '
        throw "Administrator privileges are required to restore this backup ($types). Re-run from an elevated PowerShell."
    }

    $results = @()
    $success = $true
    foreach ($entry in $entries) {
        $entryId = if ($entry.id) { [string]$entry.id } else { [string]$entry.type }
        try {
            Restore-StayClosedBackupEntry -Entry $entry -BackupDir $backup.BackupDir
            $results += [pscustomobject]@{
                RuleId  = $entryId
                Type    = [string]$entry.type
                Status  = 'RESTORED'
                Message = ''
            }
        } catch {
            $success = $false
            Write-StayClosedLog -Message "Restore: entry '$entryId' failed: $($_.Exception.Message)" -Level 'ERROR'
            $results += [pscustomobject]@{
                RuleId  = $entryId
                Type    = [string]$entry.type
                Status  = 'FAILED'
                Message = $_.Exception.Message
            }
        }
    }

    if ($success) {
        $newName = 'backup.restored-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss')
        try {
            Rename-Item -LiteralPath $backup.BackupFile -NewName $newName -ErrorAction Stop
            Write-StayClosedLog -Message "Restore: backup marked restored ('$newName')." -Level 'INFO'
        } catch {
            Write-StayClosedLog -Message "Restore: could not rename backup file: $($_.Exception.Message)" -Level 'WARN'
        }
    }

    Write-StayClosedLog -Message ("Restore: '{0}' finished; success={1}; entries={2}." -f $p.id, $success, $entries.Count) -Level 'INFO'
    return [pscustomobject]@{
        ProfileId  = $p.id
        ProfileName = $p.name
        Success    = $success
        BackupFile = $backup.BackupFile
        BackupDir  = $backup.BackupDir
        Results    = @($results)
    }
}

function Invoke-StayClosedLaunch {
    param([Parameter(Mandatory)][string]$Profile)
    $p = Get-StayClosedProfile -Id $Profile
    return Invoke-StayClosedLaunchWork -Profile $p
}

function Invoke-StayClosedCleanup {
    param(
        [Parameter(Mandatory)][string]$Profile,
        [switch]$Force
    )
    $p = Get-StayClosedProfile -Id $Profile
    return Invoke-StayClosedCleanupWorkCommand -Profile $p -Force:$Force
}

function Test-StayClosedEnvironment {
    $checks = @()

    $isWindows = ($env:OS -eq 'Windows_NT')
    $checks += [pscustomobject]@{ Name = 'Windows'; Required = $true; Ok = $isWindows; Detail = if ($isWindows) { 'Windows detected' } else { 'Not Windows' } }

    $version = $PSVersionTable.PSVersion
    $psOk = ($version.Major -gt 5) -or (($version.Major -eq 5) -and ($version.Minor -ge 1))
    $checks += [pscustomobject]@{ Name = 'PowerShell >= 5.1'; Required = $true; Ok = $psOk; Detail = $version.ToString() }

    $commands = @('Get-CimInstance', 'Get-Service', 'Stop-Service', 'Get-ScheduledTask', 'Set-Service', 'Get-AppxPackage')
    $missing = @()
    foreach ($cmd in $commands) {
        if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) { $missing += $cmd }
    }
    $checks += [pscustomobject]@{ Name = 'Required cmdlets'; Required = $true; Ok = ($missing.Count -eq 0); Detail = if ($missing.Count -eq 0) { 'All available' } else { "Missing: $($missing -join ', ')" } }

    $repoRoot = Get-StayClosedRepoRoot
    $cliPath = Join-Path $repoRoot 'stayclosed.ps1'
    $checks += [pscustomobject]@{ Name = 'CLI entry point'; Required = $true; Ok = (Test-Path -LiteralPath $cliPath); Detail = $cliPath }

    $dataRoot = Get-StayClosedDataRoot
    $writable = $false
    $probe = Join-Path $dataRoot ('doctor-{0}.tmp' -f [guid]::NewGuid().ToString('N'))
    try {
        Ensure-StayClosedDirectory -Path $dataRoot
        [System.IO.File]::WriteAllText($probe, 'ok')
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        $writable = $true
    } catch { $writable = $false }
    $checks += [pscustomobject]@{ Name = 'Data directory writable'; Required = $true; Ok = $writable; Detail = $dataRoot }

    $profiles = @(Get-StayClosedProfileList)
    $checks += [pscustomobject]@{ Name = 'Profiles'; Required = $false; Ok = $true; Detail = "$($profiles.Count) available: $(($profiles | ForEach-Object { $_.id }) -join ', ')" }

    $isAdmin = Test-StayClosedAdministrator
    $checks += [pscustomobject]@{ Name = 'Administrator'; Required = $false; Ok = $isAdmin; Detail = if ($isAdmin) { 'Elevated: can apply machine-level rules' } else { 'Not elevated: user-level rules only' } }

    $requiredFailed = @($checks | Where-Object { $_.Required -and -not $_.Ok })
    return [pscustomobject]@{
        Success  = ($requiredFailed.Count -eq 0)
        Checks   = @($checks)
        RepoRoot = $repoRoot
        DataRoot = $dataRoot
        IsAdmin  = $isAdmin
        Profiles = @($profiles)
    }
}
