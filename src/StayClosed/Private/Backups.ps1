# Backup/restore storage helpers.

function Get-StayClosedBackupRoot {
    return (Join-Path (Get-StayClosedDataRoot) 'backups')
}

function New-StayClosedBackupDirectory {
    param([Parameter(Mandatory)][string]$ProfileId)
    $root = Get-StayClosedBackupRoot
    Ensure-StayClosedDirectory -Path $root
    $folder = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss-fff'), (Get-StayClosedSafeName -Text $ProfileId)
    $dir = Join-Path $root $folder
    Ensure-StayClosedDirectory -Path $dir
    return $dir
}

function Save-StayClosedBackup {
    param(
        [Parameter(Mandatory)][string]$BackupDir,
        [Parameter(Mandatory)]$Data
    )
    $path = Join-Path $BackupDir 'backup.json'
    Write-StayClosedJsonFile -Path $path -Data $Data
    return $path
}

function Get-StayClosedBackup {
    param(
        [string]$ProfileId,
        [string]$BackupPath
    )
    $file = $null
    if (-not [string]::IsNullOrWhiteSpace($BackupPath)) {
        $expanded = Expand-StayClosedPath $BackupPath
        if (Test-Path -LiteralPath $expanded -PathType Container) {
            $file = Join-Path $expanded 'backup.json'
        } else {
            $file = $expanded
        }
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
            throw "Backup file not found: $file"
        }
    } else {
        $root = Get-StayClosedBackupRoot
        if (-not (Test-Path -LiteralPath $root)) {
            throw "No backups found in '$root'."
        }
        $candidates = @()
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $candidateFile = Join-Path $dir.FullName 'backup.json'
            if (-not (Test-Path -LiteralPath $candidateFile -PathType Leaf)) { continue }
            try {
                $data = Read-StayClosedJsonFile -Path $candidateFile
                if ($ProfileId -and ([string]$data.profileId -ne [string]$ProfileId)) { continue }
                $candidates += [pscustomobject]@{
                    BackupFile = $candidateFile
                    BackupDir  = $dir.FullName
                    Data       = $data
                    SortKey    = [string]$data.createdAt
                }
            } catch {
                Write-StayClosedLog -Message "Ignoring unreadable backup '$candidateFile': $($_.Exception.Message)" -Level 'WARN'
            }
        }
        if ($candidates.Count -eq 0) {
            $msg = if ($ProfileId) { "No backup found for profile '$ProfileId'." } else { 'No backup found.' }
            throw $msg
        }
        $latest = @($candidates | Sort-Object SortKey -Descending)[0]
        $file = $latest.BackupFile
    }

    $data = Read-StayClosedJsonFile -Path $file
    return [pscustomobject]@{
        BackupFile = $file
        BackupDir  = Split-Path -Parent $file
        Data       = $data
    }
}
