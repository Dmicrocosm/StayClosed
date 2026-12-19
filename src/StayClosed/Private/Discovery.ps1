# Read-only auto-start discovery to help authoring profiles.

function Test-StayClosedHintMatch {
    param(
        [string]$Text,
        [string]$Hint
    )
    if ([string]::IsNullOrWhiteSpace($Hint)) { return $true }
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    return ($Text -like "*$Hint*")
}

function ConvertTo-StayClosedRuleHint {
    param([Parameter(Mandatory)]$Rule)
    return ($Rule | ConvertTo-Json -Compress -Depth 6)
}

function Resolve-StayClosedShortcut {
    param([Parameter(Mandatory)][string]$Path)
    try {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($Path)
        return [pscustomobject]@{
            TargetPath = [string]$shortcut.TargetPath
            Arguments  = [string]$shortcut.Arguments
        }
    } catch {
        return [pscustomobject]@{ TargetPath = ''; Arguments = '' }
    }
}

function Get-StayClosedDiscovery {
    param([string]$Hint = '')

    $results = @()

    # 1. Run / RunOnce values (HKCU + HKLM, 64-bit and WOW6432Node).
    $runKeys = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce'
    )
    foreach ($keyPath in $runKeys) {
        if (-not (Test-Path -LiteralPath $keyPath)) { continue }
        $props = Get-ItemProperty -LiteralPath $keyPath -ErrorAction SilentlyContinue
        if ($null -eq $props) { continue }
        foreach ($prop in $props.PSObject.Properties) {
            if ($prop.Name -like 'PS*') { continue }
            $value = [string]$prop.Value
            if (-not ((Test-StayClosedHintMatch -Text $prop.Name -Hint $Hint) -or (Test-StayClosedHintMatch -Text $value -Hint $Hint))) { continue }
            $rule = [pscustomobject]@{ type = 'registry-run'; key = $keyPath; name = $prop.Name }
            $results += [pscustomobject]@{
                Type          = 'Run'
                Name          = $prop.Name
                State         = 'present'
                Detail        = $value
                SuggestedRule = ConvertTo-StayClosedRuleHint -Rule $rule
                Rule          = $rule
            }
        }
    }

    # 2. Startup folders (user + common).
    foreach ($scope in @('user', 'common')) {
        $dir = Get-StayClosedStartupDirectory -Scope $scope
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($file in @(Get-ChildItem -LiteralPath $dir -File -Force -ErrorAction SilentlyContinue)) {
            $target = ''
            $arguments = ''
            if ($file.Extension -ieq '.lnk') {
                $resolved = Resolve-StayClosedShortcut -Path $file.FullName
                $target = $resolved.TargetPath
                $arguments = $resolved.Arguments
            }
            if (-not ((Test-StayClosedHintMatch -Text $file.Name -Hint $Hint) -or (Test-StayClosedHintMatch -Text $target -Hint $Hint))) { continue }
            $rule = [pscustomobject]@{ type = 'startup-folder'; scope = $scope; name = $file.Name }
            $detail = if ($target) { ($target + ' ' + $arguments).Trim() } else { $file.FullName }
            $results += [pscustomobject]@{
                Type          = 'StartupFolder'
                Name          = $file.Name
                State         = 'present'
                Detail        = $detail
                SuggestedRule = ConvertTo-StayClosedRuleHint -Rule $rule
                Rule          = $rule
            }
        }
    }

    # 3. Scheduled tasks.
    $tasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
    foreach ($task in $tasks) {
        $actionTexts = @()
        foreach ($action in @($task.Actions)) {
            if ($null -eq $action) { continue }
            $execute = [string]$action.Execute
            $arguments = [string]$action.Arguments
            if ($execute) { $actionTexts += ($execute + ' ' + $arguments).Trim() }
        }
        $actionText = $actionTexts -join ' | '
        if (-not ((Test-StayClosedHintMatch -Text ([string]$task.TaskName) -Hint $Hint) -or
                  (Test-StayClosedHintMatch -Text ([string]$task.TaskPath) -Hint $Hint) -or
                  (Test-StayClosedHintMatch -Text $actionText -Hint $Hint))) { continue }
        $rule = [pscustomobject]@{ type = 'scheduled-task'; taskName = [string]$task.TaskName; taskPath = [string]$task.TaskPath }
        $results += [pscustomobject]@{
            Type          = 'ScheduledTask'
            Name          = [string]$task.TaskName
            State         = [string]$task.State
            Detail        = ('{0}{1}' -f $task.TaskPath, $actionText)
            SuggestedRule = ConvertTo-StayClosedRuleHint -Rule $rule
            Rule          = $rule
        }
    }

    # 4. Services (including MSIX packaged services such as CoworkVMService).
    $services = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)
    foreach ($svc in $services) {
        $text = '{0} {1} {2} {3}' -f [string]$svc.Name, [string]$svc.DisplayName, [string]$svc.PathName, [string]$svc.Description
        if (-not (Test-StayClosedHintMatch -Text $text -Hint $Hint)) { continue }
        $isPackaged = ([string]$svc.PathName -match '\\WindowsApps\\')
        $rule = [pscustomobject]@{
            type        = 'service'
            serviceName = [string]$svc.Name
            method      = if ($isPackaged) { 'registry' } else { 'scm' }
            action      = 'manual'
        }
        $results += [pscustomobject]@{
            Type          = 'Service'
            Name          = [string]$svc.Name
            State         = ('{0} / {1}' -f $svc.State, $svc.StartMode)
            Detail        = ('{0}  [{1}]' -f [string]$svc.DisplayName, [string]$svc.PathName)
            SuggestedRule = ConvertTo-StayClosedRuleHint -Rule $rule
            Rule          = $rule
        }
    }

    # 5. Packaged app (AppX) startup tasks in the current user's AppModel data.
    $appModelBase = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'
    if (Test-Path -LiteralPath $appModelBase) {
        foreach ($packageKey in @(Get-ChildItem -LiteralPath $appModelBase -ErrorAction SilentlyContinue)) {
            $packageFamily = $packageKey.PSChildName
            foreach ($taskKey in @(Get-ChildItem -LiteralPath $packageKey.PSPath -ErrorAction SilentlyContinue)) {
                $taskId = $taskKey.PSChildName
                $props = Get-ItemProperty -LiteralPath $taskKey.PSPath -ErrorAction SilentlyContinue
                if ($null -eq $props -or $null -eq $props.State) { continue }
                $looksLikeStartup = ($taskId -match 'Startup') -or ($null -ne $props.UserEnabledStartupOnce) -or ($null -ne $props.ShowNotification)
                if (-not $looksLikeStartup) { continue }
                if (-not ((Test-StayClosedHintMatch -Text $packageFamily -Hint $Hint) -or (Test-StayClosedHintMatch -Text $taskId -Hint $Hint))) { continue }
                $stateNum = [int]$props.State
                $stateLabel = switch ($stateNum) {
                    0 { '0 (disabled)' }
                    1 { '1 (disabled by user)' }
                    2 { '2 (enabled)' }
                    3 { '3 (enabled by user)' }
                    default { [string]$stateNum }
                }
                $rule = [pscustomobject]@{ type = 'appx-startup-task'; packageFamily = $packageFamily; taskId = $taskId }
                $results += [pscustomobject]@{
                    Type          = 'AppxStartupTask'
                    Name          = ('{0}!{1}' -f $packageFamily, $taskId)
                    State         = $stateLabel
                    Detail        = ('State={0} at {1}' -f $stateNum, $taskKey.PSPath)
                    SuggestedRule = ConvertTo-StayClosedRuleHint -Rule $rule
                    Rule          = $rule
                }
            }
        }
    }

    return @($results | Sort-Object Type, Name)
}
