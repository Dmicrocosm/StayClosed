# Auto-start rule inspection, apply, and restore.

function Test-StayClosedRuleRequiresAdmin {
    param([Parameter(Mandatory)]$Rule)
    switch ([string]$Rule.type) {
        'registry-run' {
            return (Test-StayClosedRegistryPathNeedsAdmin -KeyPath ([string]$Rule.key))
        }
        'startup-folder' {
            return ($Rule.scope -and ([string]$Rule.scope -eq 'common'))
        }
        'scheduled-task' { return $true }
        'service' { return $true }
        'appx-startup-task' { return $false }
        default { throw "Unsupported autostart rule type '$($Rule.type)'." }
    }
}

function Test-StayClosedBackupEntryRequiresAdmin {
    param([Parameter(Mandatory)]$Entry)
    switch ([string]$Entry.type) {
        'registry-run' { return (Test-StayClosedRegistryPathNeedsAdmin -KeyPath ([string]$Entry.key)) }
        'startup-folder' { return ($Entry.scope -and ([string]$Entry.scope -eq 'common')) }
        'scheduled-task' { return $true }
        'service' { return $true }
        'appx-startup-task' { return $false }
        default { return $false }
    }
}

function Get-StayClosedRegistryRunRuleState {
    param([Parameter(Mandatory)]$Rule)
    $keyPath = Expand-StayClosedPath ([string]$Rule.key)
    $name = [string]$Rule.name
    $keyExists = Test-Path -LiteralPath $keyPath
    $exists = $false
    $value = $null
    $kind = $null

    if ($keyExists) {
        $key = Get-Item -LiteralPath $keyPath -ErrorAction Stop
        try {
            $names = @($key.GetValueNames())
            if ($names -contains $name) {
                $exists = $true
                $value = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                $kind = $key.GetValueKind($name).ToString()
            }
        } finally {
            $key.Close()
        }
    }

    $displayValue = if ($value -is [array]) { $value -join ';' } else { [string]$value }
    $skip = $false
    if ($exists -and $Rule.valuePattern) {
        if ($displayValue -notmatch [string]$Rule.valuePattern) { $skip = $true }
    }

    $backup = $null
    if ($exists -and -not $skip) {
        $backup = [pscustomobject]@{
            key   = $keyPath
            name  = $name
            value = $value
            kind  = $kind
        }
    }

    return [pscustomobject]@{
        RuleId      = [string]$Rule.id
        Type        = 'registry-run'
        Description = [string]$Rule.description
        Current     = if ($exists) { "present: $displayValue" } else { 'absent' }
        Target      = 'absent'
        Ok          = ((-not $exists) -or $skip)
        Skipped     = $skip
        Backup      = $backup
        Message     = if ($skip) { 'Value does not match valuePattern; not touched.' } else { '' }
    }
}

function Disable-StayClosedRegistryRunRule {
    param(
        [Parameter(Mandatory)]$Rule,
        [Parameter(Mandatory)]$State
    )
    if ($State.Skipped -or $null -eq $State.Backup) { return $null }
    $b = $State.Backup
    Remove-ItemProperty -LiteralPath $b.key -Name $b.name -ErrorAction Stop
    Write-StayClosedLog -Message "Apply: removed Run value '$($b.name)' from '$($b.key)'." -Level 'INFO'
    return [pscustomobject]@{
        id    = [string]$Rule.id
        type  = 'registry-run'
        key   = $b.key
        name  = $b.name
        value = $b.value
        kind  = $b.kind
    }
}

function Restore-StayClosedRegistryRunRule {
    param([Parameter(Mandatory)]$Entry)
    if (-not (Test-Path -LiteralPath $Entry.key)) {
        New-Item -Path $Entry.key -Force | Out-Null
    }
    New-ItemProperty -LiteralPath $Entry.key -Name $Entry.name -Value $Entry.value -PropertyType $Entry.kind -Force -ErrorAction Stop | Out-Null
    Write-StayClosedLog -Message "Restore: recreated Run value '$($Entry.name)' at '$($Entry.key)'." -Level 'INFO'
}

function Get-StayClosedStartupFolderRuleState {
    param([Parameter(Mandatory)]$Rule)
    $scope = if ($Rule.scope) { [string]$Rule.scope } else { 'user' }
    $dir = Get-StayClosedStartupDirectory -Scope $scope
    $pattern = [string]$Rule.name
    $files = @()
    if (Test-Path -LiteralPath $dir) {
        $files = @(Get-ChildItem -LiteralPath $dir -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like $pattern })
    }
    $names = @($files | ForEach-Object { $_.Name })
    $backupFiles = @($files | ForEach-Object { [pscustomobject]@{ originalPath = $_.FullName; name = $_.Name } })
    return [pscustomobject]@{
        RuleId      = [string]$Rule.id
        Type        = 'startup-folder'
        Description = [string]$Rule.description
        Current     = if ($files.Count -gt 0) { "present: $($names -join ', ')" } else { 'absent' }
        Target      = 'absent'
        Ok          = ($files.Count -eq 0)
        Skipped     = $false
        Backup      = if ($files.Count -gt 0) { $backupFiles } else { $null }
        Message     = ''
        Scope       = $scope
    }
}

function Disable-StayClosedStartupFolderRule {
    param(
        [Parameter(Mandatory)]$Rule,
        [Parameter(Mandatory)]$State,
        [Parameter(Mandatory)][string]$BackupDir
    )
    if ($State.Ok -or $null -eq $State.Backup) { return $null }
    $filesDir = Join-Path $BackupDir 'files'
    Ensure-StayClosedDirectory -Path $filesDir
    $moved = @()
    try {
        foreach ($file in @($State.Backup)) {
            if (-not (Test-Path -LiteralPath $file.originalPath)) { continue }
            $destName = $file.name
            $dest = Join-Path $filesDir $destName
            if (Test-Path -LiteralPath $dest) {
                $base = [System.IO.Path]::GetFileNameWithoutExtension($file.name)
                $ext = [System.IO.Path]::GetExtension($file.name)
                $destName = '{0}-{1}{2}' -f $base, ([guid]::NewGuid().ToString('N').Substring(0, 8)), $ext
                $dest = Join-Path $filesDir $destName
            }
            Move-Item -LiteralPath $file.originalPath -Destination $dest -ErrorAction Stop
            $moved += [pscustomobject]@{
                originalPath = $file.originalPath
                backupFile   = ('files\' + $destName)
                name         = $file.name
            }
        }
    } catch {
        foreach ($m in $moved) {
            try {
                Move-Item -LiteralPath (Join-Path $BackupDir $m.backupFile) -Destination $m.originalPath -Force -ErrorAction Stop
            } catch { }
        }
        throw
    }
    Write-StayClosedLog -Message "Apply: moved $($moved.Count) Startup item(s) to backup." -Level 'INFO'
    return [pscustomobject]@{
        id    = [string]$Rule.id
        type  = 'startup-folder'
        scope = $State.Scope
        files = @($moved)
    }
}

function Restore-StayClosedStartupFolderRule {
    param(
        [Parameter(Mandatory)]$Entry,
        [Parameter(Mandatory)][string]$BackupDir
    )
    foreach ($file in @($Entry.files)) {
        $source = Join-Path $BackupDir $file.backupFile
        if (-not (Test-Path -LiteralPath $source)) {
            throw "Backup file is missing: $source"
        }
        $parent = Split-Path -Parent $file.originalPath
        if ($parent -and -not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        if (Test-Path -LiteralPath $file.originalPath) {
            throw "Cannot restore Startup item because destination already exists: $($file.originalPath)"
        }
        Move-Item -LiteralPath $source -Destination $file.originalPath -ErrorAction Stop
        Write-StayClosedLog -Message "Restore: moved Startup item back to '$($file.originalPath)'." -Level 'INFO'
    }
}

function Get-StayClosedScheduledTaskRuleState {
    param([Parameter(Mandatory)]$Rule)
    $taskName = [string]$Rule.taskName
    $taskPath = if ($Rule.taskPath) { [string]$Rule.taskPath } else { '\' }
    $task = $null
    try {
        $task = Get-ScheduledTask -TaskName $taskName -TaskPath $taskPath -ErrorAction Stop
    } catch {
        $task = $null
    }
    if ($null -eq $task) {
        $allTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
        $match = @($allTasks | Where-Object {
            ([string]$_.TaskName -eq $taskName) -and ([string]$_.TaskPath -eq $taskPath)
        }) | Select-Object -First 1
        if ($null -ne $match) {
            throw "Scheduled task '$taskPath$taskName' exists but could not be queried. Administrator privileges may be required."
        }
    }
    if ($null -eq $task) {
        return [pscustomobject]@{
            RuleId      = [string]$Rule.id
            Type        = 'scheduled-task'
            Description = [string]$Rule.description
            Current     = 'not found'
            Target      = 'Disabled'
            Ok          = $true
            Skipped     = $true
            Backup      = $null
            Message     = 'Task not found; nothing to disable.'
            TaskName    = $taskName
            TaskPath    = $taskPath
        }
    }
    $state = [string]$task.State
    $ok = ($state -eq 'Disabled')
    $backup = $null
    if (-not $ok) {
        $backup = [pscustomobject]@{
            taskName      = $taskName
            taskPath      = $taskPath
            originalState = $state
        }
    }
    return [pscustomobject]@{
        RuleId      = [string]$Rule.id
        Type        = 'scheduled-task'
        Description = [string]$Rule.description
        Current     = $state
        Target      = 'Disabled'
        Ok          = $ok
        Skipped     = $false
        Backup      = $backup
        Message     = ''
        TaskName    = $taskName
        TaskPath    = $taskPath
    }
}

function Disable-StayClosedScheduledTaskRule {
    param(
        [Parameter(Mandatory)]$Rule,
        [Parameter(Mandatory)]$State
    )
    if ($State.Skipped -or $null -eq $State.Backup) { return $null }
    $b = $State.Backup
    Disable-ScheduledTask -TaskName $b.taskName -TaskPath $b.taskPath -ErrorAction Stop | Out-Null
    Write-StayClosedLog -Message "Apply: disabled scheduled task '$($b.taskPath)$($b.taskName)' (was $($b.originalState))." -Level 'INFO'
    return [pscustomobject]@{
        id            = [string]$Rule.id
        type          = 'scheduled-task'
        taskName      = $b.taskName
        taskPath      = $b.taskPath
        originalState = $b.originalState
    }
}

function Restore-StayClosedScheduledTaskRule {
    param([Parameter(Mandatory)]$Entry)
    if ([string]$Entry.originalState -ne 'Disabled') {
        Enable-ScheduledTask -TaskName $Entry.taskName -TaskPath $Entry.taskPath -ErrorAction Stop | Out-Null
        Write-StayClosedLog -Message "Restore: enabled scheduled task '$($Entry.taskPath)$($Entry.taskName)'." -Level 'INFO'
    }
}

function Get-StayClosedServiceRuleState {
    param([Parameter(Mandatory)]$Rule)
    $name = [string]$Rule.serviceName
    $action = if ($Rule.action) { [string]$Rule.action } else { 'manual' }
    $method = if ($Rule.method) { [string]$Rule.method } else { 'scm' }

    if ($method -eq 'registry') {
        $keyPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$name"
        if (-not (Test-Path -LiteralPath $keyPath)) {
            return [pscustomobject]@{
                RuleId      = [string]$Rule.id
                Type        = 'service'
                Description = [string]$Rule.description
                Current     = 'not found'
                Target      = if ($action -eq 'disabled') { 'Disabled (4)' } else { 'Manual (3)' }
                Ok          = $true
                Skipped     = $true
                Backup      = $null
                Message     = 'Service not found; nothing to change.'
                ServiceName = $name
                Method      = $method
                Action      = $action
            }
        }
        $start = [int](Get-ItemProperty -LiteralPath $keyPath -ErrorAction Stop).Start
        $targetStart = if ($action -eq 'disabled') { 4 } else { 3 }
        $ok = ($start -eq $targetStart)
        $backup = $null
        if (-not $ok) {
            $backup = [pscustomobject]@{
                serviceName  = $name
                method       = 'registry'
                originalStart = $start
            }
        }
        $scm = Get-Service -Name $name -ErrorAction SilentlyContinue
        return [pscustomobject]@{
            RuleId      = [string]$Rule.id
            Type        = 'service'
            Description = [string]$Rule.description
            Current     = Get-StayClosedServiceStartLabel -Start $start
            Target      = Get-StayClosedServiceStartLabel -Start $targetStart
            Ok          = $ok
            Skipped     = $false
            Backup      = $backup
            Message     = if ($ok) { '' } else { 'SCM behavior may stay cached until reboot.' }
            ServiceName = $name
            Method      = $method
            Action      = $action
            ServiceStatus = if ($scm) { [string]$scm.Status } else { 'NotFound' }
        }
    }

    $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
    if ($null -eq $svc) {
        return [pscustomobject]@{
            RuleId      = [string]$Rule.id
            Type        = 'service'
            Description = [string]$Rule.description
            Current     = 'not found'
            Target      = if ($action -eq 'disabled') { 'Disabled' } else { 'Manual' }
            Ok          = $true
            Skipped     = $true
            Backup      = $null
            Message     = 'Service not found; nothing to change.'
            ServiceName = $name
            Method      = $method
            Action      = $action
        }
    }
    $current = [string]$svc.StartType
    $target = if ($action -eq 'disabled') { 'Disabled' } else { 'Manual' }
    $ok = ($current -eq $target)
    $backup = $null
    if (-not $ok) {
        $backup = [pscustomobject]@{
            serviceName     = $name
            method          = 'scm'
            originalStartType = $current
        }
    }
    return [pscustomobject]@{
        RuleId        = [string]$Rule.id
        Type          = 'service'
        Description   = [string]$Rule.description
        Current       = $current
        Target        = $target
        Ok            = $ok
        Skipped       = $false
        Backup        = $backup
        Message       = ''
        ServiceName   = $name
        Method        = $method
        Action        = $action
        ServiceStatus = [string]$svc.Status
    }
}

function Set-StayClosedServiceRuleTarget {
    param(
        [Parameter(Mandatory)]$Rule,
        [Parameter(Mandatory)]$State
    )
    if ($State.Skipped -or $null -eq $State.Backup) { return $null }
    $b = $State.Backup
    $action = if ($Rule.action) { [string]$Rule.action } else { 'manual' }

    if ([string]$b.method -eq 'registry') {
        $keyPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$($b.serviceName)"
        $targetStart = if ($action -eq 'disabled') { 4 } else { 3 }
        Set-ItemProperty -LiteralPath $keyPath -Name Start -Value $targetStart -Type DWord -ErrorAction Stop
        Write-StayClosedLog -Message "Apply: set service '$($b.serviceName)' Start=$targetStart via registry (was $($b.originalStart)). Reboot required for SCM to reload it." -Level 'INFO'
        return [pscustomobject]@{
            id            = [string]$Rule.id
            type          = 'service'
            serviceName   = $b.serviceName
            method        = 'registry'
            originalStart = $b.originalStart
            targetStart   = $targetStart
        }
    }

    $targetType = if ($action -eq 'disabled') { 'Disabled' } else { 'Manual' }
    Set-Service -Name $b.serviceName -StartupType $targetType -ErrorAction Stop
    Write-StayClosedLog -Message "Apply: set service '$($b.serviceName)' startup type to $targetType (was $($b.originalStartType))." -Level 'INFO'
    return [pscustomobject]@{
        id                = [string]$Rule.id
        type              = 'service'
        serviceName       = $b.serviceName
        method            = 'scm'
        originalStartType = $b.originalStartType
        targetStartType   = $targetType
    }
}

function Restore-StayClosedServiceRule {
    param([Parameter(Mandatory)]$Entry)
    if ([string]$Entry.method -eq 'registry') {
        $keyPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$($Entry.serviceName)"
        Set-ItemProperty -LiteralPath $keyPath -Name Start -Value ([int]$Entry.originalStart) -Type DWord -ErrorAction Stop
        Write-StayClosedLog -Message "Restore: set service '$($Entry.serviceName)' Start=$($Entry.originalStart) via registry." -Level 'INFO'
        return
    }
    Set-Service -Name $Entry.serviceName -StartupType ([string]$Entry.originalStartType) -ErrorAction Stop
    Write-StayClosedLog -Message "Restore: set service '$($Entry.serviceName)' startup type to $($Entry.originalStartType)." -Level 'INFO'
}

function Get-StayClosedAppxStartupTaskRuleState {
    param([Parameter(Mandatory)]$Rule)
    $keyPath = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\$($Rule.packageFamily)\$($Rule.taskId)"
    if (-not (Test-Path -LiteralPath $keyPath)) {
        return [pscustomobject]@{
            RuleId      = [string]$Rule.id
            Type        = 'appx-startup-task'
            Description = [string]$Rule.description
            Current     = 'not found'
            Target      = 'State=0 (disabled)'
            Ok          = $true
            Skipped     = $true
            Backup      = $null
            Message     = 'Startup task key not found; nothing to disable.'
            PackageFamily = [string]$Rule.packageFamily
            TaskId      = [string]$Rule.taskId
        }
    }
    $props = Get-ItemProperty -LiteralPath $keyPath -ErrorAction Stop
    if ($null -eq $props.State) {
        return [pscustomobject]@{
            RuleId      = [string]$Rule.id
            Type        = 'appx-startup-task'
            Description = [string]$Rule.description
            Current     = 'State missing'
            Target      = 'State=0 (disabled)'
            Ok          = $false
            Skipped     = $false
            Backup      = [pscustomobject]@{ packageFamily = [string]$Rule.packageFamily; taskId = [string]$Rule.taskId; originalState = $null }
            Message     = 'State value is missing.'
            PackageFamily = [string]$Rule.packageFamily
            TaskId      = [string]$Rule.taskId
        }
    }
    $stateText = [int]$props.State
    $ok = ($stateText -eq 0)
    $backup = $null
    if (-not $ok) {
        $backup = [pscustomobject]@{
            packageFamily = [string]$Rule.packageFamily
            taskId        = [string]$Rule.taskId
            originalState = $stateText
        }
    }
    return [pscustomobject]@{
        RuleId      = [string]$Rule.id
        Type        = 'appx-startup-task'
        Description = [string]$Rule.description
        Current     = "State=$stateText"
        Target      = 'State=0 (disabled)'
        Ok          = $ok
        Skipped     = $false
        Backup      = $backup
        Message     = ''
        PackageFamily = [string]$Rule.packageFamily
        TaskId      = [string]$Rule.taskId
    }
}

function Disable-StayClosedAppxStartupTaskRule {
    param(
        [Parameter(Mandatory)]$Rule,
        [Parameter(Mandatory)]$State
    )
    if ($State.Skipped -or $null -eq $State.Backup) { return $null }
    $b = $State.Backup
    $keyPath = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\$($b.packageFamily)\$($b.taskId)"
    Set-ItemProperty -LiteralPath $keyPath -Name State -Value 0 -Type DWord -ErrorAction Stop
    Write-StayClosedLog -Message "Apply: disabled AppX startup task '$($b.packageFamily)!$($b.taskId)' (was State=$($b.originalState))." -Level 'INFO'
    return [pscustomobject]@{
        id            = [string]$Rule.id
        type          = 'appx-startup-task'
        packageFamily = $b.packageFamily
        taskId        = $b.taskId
        originalState = $b.originalState
    }
}

function Restore-StayClosedAppxStartupTaskRule {
    param([Parameter(Mandatory)]$Entry)
    $keyPath = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\$($Entry.packageFamily)\$($Entry.taskId)"
    if (-not (Test-Path -LiteralPath $keyPath)) {
        throw "AppX startup task key no longer exists: $keyPath"
    }
    if ($null -eq $Entry.originalState) {
        Remove-ItemProperty -LiteralPath $keyPath -Name State -ErrorAction SilentlyContinue
    } else {
        Set-ItemProperty -LiteralPath $keyPath -Name State -Value ([int]$Entry.originalState) -Type DWord -ErrorAction Stop
    }
    Write-StayClosedLog -Message "Restore: set AppX startup task '$($Entry.packageFamily)!$($Entry.taskId)' State=$($Entry.originalState)." -Level 'INFO'
}

function Get-StayClosedRuleState {
    param([Parameter(Mandatory)]$Rule)
    switch ([string]$Rule.type) {
        'registry-run' { return Get-StayClosedRegistryRunRuleState -Rule $Rule }
        'startup-folder' { return Get-StayClosedStartupFolderRuleState -Rule $Rule }
        'scheduled-task' { return Get-StayClosedScheduledTaskRuleState -Rule $Rule }
        'service' { return Get-StayClosedServiceRuleState -Rule $Rule }
        'appx-startup-task' { return Get-StayClosedAppxStartupTaskRuleState -Rule $Rule }
        default { throw "Unsupported autostart rule type '$($Rule.type)'." }
    }
}

function Invoke-StayClosedRuleApply {
    param(
        [Parameter(Mandatory)]$Rule,
        [Parameter(Mandatory)]$State,
        [Parameter(Mandatory)][string]$BackupDir
    )
    switch ([string]$Rule.type) {
        'registry-run' { return Disable-StayClosedRegistryRunRule -Rule $Rule -State $State }
        'startup-folder' { return Disable-StayClosedStartupFolderRule -Rule $Rule -State $State -BackupDir $BackupDir }
        'scheduled-task' { return Disable-StayClosedScheduledTaskRule -Rule $Rule -State $State }
        'service' { return Set-StayClosedServiceRuleTarget -Rule $Rule -State $State }
        'appx-startup-task' { return Disable-StayClosedAppxStartupTaskRule -Rule $Rule -State $State }
        default { throw "Unsupported autostart rule type '$($Rule.type)'." }
    }
}

function Restore-StayClosedBackupEntry {
    param(
        [Parameter(Mandatory)]$Entry,
        [Parameter(Mandatory)][string]$BackupDir
    )
    switch ([string]$Entry.type) {
        'registry-run' { Restore-StayClosedRegistryRunRule -Entry $Entry }
        'startup-folder' { Restore-StayClosedStartupFolderRule -Entry $Entry -BackupDir $BackupDir }
        'scheduled-task' { Restore-StayClosedScheduledTaskRule -Entry $Entry }
        'service' { Restore-StayClosedServiceRule -Entry $Entry }
        'appx-startup-task' { Restore-StayClosedAppxStartupTaskRule -Entry $Entry }
        default { throw "Unsupported backup entry type '$($Entry.type)'." }
    }
}
