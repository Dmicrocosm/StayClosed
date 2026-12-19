# Profile discovery, loading and validation.

function Get-StayClosedProfileSearchDirectories {
    $repoRoot = Get-StayClosedRepoRoot
    $dirs = @(
        (Join-Path $repoRoot 'presets'),
        (Join-Path $repoRoot 'profiles'),
        (Join-Path (Get-StayClosedDataRoot) 'profiles')
    )
    return @($dirs | Where-Object { Test-Path -LiteralPath $_ })
}

function Get-StayClosedProfileIds {
    $ids = @()
    foreach ($dir in Get-StayClosedProfileSearchDirectories) {
        foreach ($file in @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
            $ids += [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
        }
    }
    return @($ids | Sort-Object -Unique)
}

function Assert-StayClosedProfile {
    param(
        [Parameter(Mandatory)]$Profile,
        [string]$Source = ''
    )
    $where = if ($Source) { "Profile '$Source'" } else { 'Profile' }

    if ($null -eq $Profile) { throw "$where is empty." }
    if ([string]::IsNullOrWhiteSpace([string]$Profile.id)) { throw "$where must have an 'id'." }
    if ([string]$Profile.id -notmatch '^[a-z0-9][a-z0-9._-]*$') {
        throw "$where has an invalid 'id' ('$($Profile.id)'). Use lowercase letters, digits, dot, underscore or hyphen."
    }
    if ([string]::IsNullOrWhiteSpace([string]$Profile.name)) { throw "$where '$($Profile.id)' must have a 'name'." }

    if ($null -eq $Profile.app) { throw "$where '$($Profile.id)' must have an 'app' section." }
    $app = $Profile.app
    $appCriteria = 0
    foreach ($prop in @('processNames', 'pathGlobs', 'commandLineGlobs')) {
        $values = @($app.$prop | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
        $appCriteria += $values.Count
    }
    if ($appCriteria -eq 0) {
        throw "$where '$($Profile.id)' app section needs at least one of processNames, pathGlobs or commandLineGlobs."
    }

    if ($null -ne $Profile.launch) {
        $launchType = [string]$Profile.launch.type
        if ($launchType -eq 'appx') {
            if ([string]::IsNullOrWhiteSpace([string]$Profile.launch.appId) -or ([string]$Profile.launch.appId -notmatch '!')) {
                throw "$where '$($Profile.id)' launch.type 'appx' needs appId like 'PackageFamily!AppId'."
            }
        } elseif ($launchType -eq 'path') {
            if ([string]::IsNullOrWhiteSpace([string]$Profile.launch.path)) {
                throw "$where '$($Profile.id)' launch.type 'path' needs a path."
            }
        } else {
            throw "$where '$($Profile.id)' has unsupported launch.type '$launchType' (use 'appx' or 'path')."
        }
    }

    $ruleIds = @{}
    foreach ($rule in @($Profile.autostart)) {
        if ($null -eq $rule) { continue }
        if ([string]::IsNullOrWhiteSpace([string]$rule.id)) { throw "$where '$($Profile.id)' has an autostart rule without an id." }
        if ([string]$rule.id -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') {
            throw "$where '$($Profile.id)' has invalid rule id '$($rule.id)'."
        }
        if ($ruleIds.ContainsKey([string]$rule.id)) { throw "$where '$($Profile.id)' has duplicate rule id '$($rule.id)'." }
        $ruleIds[[string]$rule.id] = $true

        switch ([string]$rule.type) {
            'registry-run' {
                if ([string]::IsNullOrWhiteSpace([string]$rule.key) -or [string]::IsNullOrWhiteSpace([string]$rule.name)) {
                    throw "$where '$($Profile.id)' rule '$($rule.id)': registry-run needs key and name."
                }
                if ([string]$rule.key -notmatch '^(HKCU:|HKLM:|HKEY_CURRENT_USER\\|HKEY_LOCAL_MACHINE\\)') {
                    throw "$where '$($Profile.id)' rule '$($rule.id)': registry-run key must start with HKCU: or HKLM:."
                }
            }
            'startup-folder' {
                if ([string]::IsNullOrWhiteSpace([string]$rule.name)) {
                    throw "$where '$($Profile.id)' rule '$($rule.id)': startup-folder needs a name (file name or wildcard)."
                }
                if ($rule.scope -and ([string]$rule.scope -notin @('user', 'common'))) {
                    throw "$where '$($Profile.id)' rule '$($rule.id)': startup-folder scope must be 'user' or 'common'."
                }
            }
            'scheduled-task' {
                if ([string]::IsNullOrWhiteSpace([string]$rule.taskName)) {
                    throw "$where '$($Profile.id)' rule '$($rule.id)': scheduled-task needs taskName."
                }
                if ($rule.taskPath -and (-not ([string]$rule.taskPath).StartsWith('\'))) {
                    throw "$where '$($Profile.id)' rule '$($rule.id)': taskPath must start with '\'."
                }
            }
            'service' {
                if ([string]::IsNullOrWhiteSpace([string]$rule.serviceName)) {
                    throw "$where '$($Profile.id)' rule '$($rule.id)': service needs serviceName."
                }
                if ($rule.action -and ([string]$rule.action -notin @('manual', 'disabled'))) {
                    throw "$where '$($Profile.id)' rule '$($rule.id)': service action must be 'manual' or 'disabled'."
                }
                if ($rule.method -and ([string]$rule.method -notin @('scm', 'registry'))) {
                    throw "$where '$($Profile.id)' rule '$($rule.id)': service method must be 'scm' or 'registry'."
                }
            }
            'appx-startup-task' {
                if ([string]::IsNullOrWhiteSpace([string]$rule.packageFamily) -or [string]::IsNullOrWhiteSpace([string]$rule.taskId)) {
                    throw "$where '$($Profile.id)' rule '$($rule.id)': appx-startup-task needs packageFamily and taskId."
                }
            }
            default {
                throw "$where '$($Profile.id)' rule '$($rule.id)' has unsupported type '$($rule.type)'."
            }
        }
    }

    if ($null -ne $Profile.cleanup) {
        if ($Profile.cleanup.quietSeconds -and ([int]$Profile.cleanup.quietSeconds -lt 0)) {
            throw "$where '$($Profile.id)': cleanup.quietSeconds must be >= 0."
        }
        if ($Profile.cleanup.startupTimeoutSeconds -and ([int]$Profile.cleanup.startupTimeoutSeconds -lt 1)) {
            throw "$where '$($Profile.id)': cleanup.startupTimeoutSeconds must be >= 1."
        }
        if ($Profile.cleanup.pollSeconds -and ([int]$Profile.cleanup.pollSeconds -lt 1)) {
            throw "$where '$($Profile.id)': cleanup.pollSeconds must be >= 1."
        }
        foreach ($svc in @($Profile.cleanup.services)) {
            if ($null -eq $svc) { continue }
            if ([string]::IsNullOrWhiteSpace([string]$svc.name)) {
                throw "$where '$($Profile.id)': every cleanup.service needs a name."
            }
        }
        foreach ($proc in @($Profile.cleanup.processes)) {
            if ($null -eq $proc) { continue }
            $criteria = 0
            foreach ($prop in @('processNames', 'pathGlobs', 'commandLineGlobs')) {
                $criteria += @($proc.$prop | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) }).Count
            }
            if ($criteria -eq 0) {
                throw "$where '$($Profile.id)': every cleanup.process needs processNames, pathGlobs or commandLineGlobs."
            }
        }
    }
}

function Get-StayClosedProfile {
    param([Parameter(Mandatory)][string]$Id)

    $path = $null
    if (Test-Path -LiteralPath $Id -PathType Leaf) {
        $path = (Resolve-Path -LiteralPath $Id).Path
    } else {
        $fileName = if ($Id -like '*.json') { $Id } else { "$Id.json" }
        # Priority: user data profiles > repo profiles > shipped presets.
        $searchDirs = @(Get-StayClosedProfileSearchDirectories)
        [array]::Reverse($searchDirs)
        foreach ($dir in $searchDirs) {
            $candidate = Join-Path $dir $fileName
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $path = $candidate
                break
            }
        }
    }

    if (-not $path) {
        $available = Get-StayClosedProfileIds
        $hint = if ($available.Count -gt 0) { " Available profiles: $($available -join ', ')" } else { '' }
        throw "Profile '$Id' was not found.$hint"
    }

    $profile = Read-StayClosedJsonFile -Path $path
    Assert-StayClosedProfile -Profile $profile -Source $path
    Add-Member -InputObject $profile -NotePropertyName SourcePath -NotePropertyValue $path -Force
    return $profile
}

function Get-StayClosedProfileList {
    $found = @{}
    foreach ($dir in Get-StayClosedProfileSearchDirectories) {
        foreach ($file in @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
            try {
                $profile = Read-StayClosedJsonFile -Path $file.FullName
                Assert-StayClosedProfile -Profile $profile -Source $file.FullName
                Add-Member -InputObject $profile -NotePropertyName SourcePath -NotePropertyValue $file.FullName -Force
                $found[[string]$profile.id] = $profile
            } catch {
                Write-StayClosedLog -Message ("Ignoring invalid profile '{0}': {1}" -f $file.FullName, $_.Exception.Message) -Level 'WARN'
            }
        }
    }
    return @($found.Values | Sort-Object id)
}
