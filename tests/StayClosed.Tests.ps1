# StayClosed tests (Pester 5).
# Run locally with Pester 5, or use .github/workflows/ci.yml.

BeforeAll {
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:ModulePath = Join-Path $script:RepoRoot 'src\StayClosed\StayClosed.psd1'
    $script:CliPath = Join-Path $script:RepoRoot 'stayclosed.ps1'
    $script:DataRoot = Join-Path $env:TEMP ('stayclosed-tests-' + [guid]::NewGuid().ToString('N'))
    $script:OrigHome = $env:STAYCLOSED_HOME
    $env:STAYCLOSED_HOME = $script:DataRoot
    Import-Module $script:ModulePath -Force
}

AfterAll {
    Remove-Module StayClosed -ErrorAction SilentlyContinue
    if ($null -eq $script:OrigHome) {
        Remove-Item Env:STAYCLOSED_HOME -ErrorAction SilentlyContinue
    } else {
        $env:STAYCLOSED_HOME = $script:OrigHome
    }
    Remove-Item -LiteralPath $script:DataRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Module and profiles' {
    It 'exports the documented commands' {
        $names = @(Get-Command -Module StayClosed | ForEach-Object { $_.Name })
        foreach ($expected in @(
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
        )) {
            $names | Should -Contain $expected
        }
    }

    It 'loads the Claude Desktop preset' {
        $p = Get-StayClosedProfile -Id 'claude-desktop'
        $p.id | Should -Be 'claude-desktop'
        $p.name | Should -Be 'Claude Desktop'
        @($p.autostart).Count | Should -Be 2
        $p.app.processNames | Should -Contain 'Claude'
        (Test-Path -LiteralPath $p.SourcePath) | Should -BeTrue
    }

    It 'lists the shipped Claude preset and the example profile' {
        $ids = @(Get-StayClosedProfileList | ForEach-Object { $_.id })
        $ids | Should -Contain 'claude-desktop'
        $ids | Should -Contain 'example-app'
    }

    It 'rejects a profile without a name' {
        $badPath = Join-Path $script:DataRoot 'bad-profile.json'
        New-Item -ItemType Directory -Path $script:DataRoot -Force | Out-Null
        Set-Content -LiteralPath $badPath -Value '{"id":"bad","app":{"processNames":["x"]}}' -Encoding UTF8
        { Get-StayClosedProfile -Id $badPath } | Should -Throw
    }

    It 'rejects an unsupported autostart rule type' {
        $badPath = Join-Path $script:DataRoot 'bad-rule.json'
        $json = @'
{
  "id": "bad-rule",
  "name": "Bad Rule",
  "app": { "processNames": ["x"] },
  "autostart": [ { "id": "r1", "type": "nonsense" } ]
}
'@
        Set-Content -LiteralPath $badPath -Value $json -Encoding UTF8
        { Get-StayClosedProfile -Id $badPath } | Should -Throw
    }

    It 'reports environment checks successfully' {
        $report = Test-StayClosedEnvironment
        $report.Success | Should -BeTrue
        ($report.Checks | Where-Object { $_.Name -eq 'Windows' }).Ok | Should -BeTrue
        $report.DataRoot | Should -Be $script:DataRoot
    }
}

Describe 'Process matching' {
    It 'matches name + path only when both match' {
        InModuleScope StayClosed {
            $process = [pscustomobject]@{
                ProcessId = 123
                Name = 'claude.exe'
                BaseName = 'claude'
                Path = (Join-Path $env:ProgramFiles 'WindowsApps\Claude_19.39161.4.0_x64__pzs8sxrjxfjjc\app\Claude.exe')
                CommandLine = 'claude.exe'
            }
            $rule = [pscustomobject]@{
                processNames = @('Claude')
                pathGlobs = @('%ProgramFiles%\WindowsApps\Claude_*\app\Claude.exe')
            }
            (Test-StayClosedProcessRuleMatch -Process $process -Rule $rule) | Should -BeTrue

            $other = [pscustomobject]@{
                ProcessId = 124
                Name = 'claude.exe'
                BaseName = 'claude'
                Path = 'C:\Tools\claude.exe'
                CommandLine = 'claude.exe'
            }
            (Test-StayClosedProcessRuleMatch -Process $other -Rule $rule) | Should -BeFalse
        }
    }

    It 'supports name-only and path-only rules' {
        InModuleScope StayClosed {
            $process = [pscustomobject]@{
                ProcessId = 200
                Name = 'helper.exe'
                BaseName = 'helper'
                Path = 'C:\Apps\Demo\helper.exe'
                CommandLine = 'helper.exe --background'
            }
            (Test-StayClosedProcessRuleMatch -Process $process -Rule ([pscustomobject]@{ processNames = @('helper') })) | Should -BeTrue
            (Test-StayClosedProcessRuleMatch -Process $process -Rule ([pscustomobject]@{ pathGlobs = @('C:\Apps\Demo\*') })) | Should -BeTrue
            (Test-StayClosedProcessRuleMatch -Process $process -Rule ([pscustomobject]@{ pathGlobs = @('C:\Apps\Other\*') })) | Should -BeFalse
            (Test-StayClosedProcessRuleMatch -Process $process -Rule ([pscustomobject]@{ commandLineGlobs = @('*--background*') })) | Should -BeTrue
        }
    }

    It 'excludes baseline process ids' {
        InModuleScope StayClosed {
            $snapshot = @(
                [pscustomobject]@{ ProcessId = 1; Name = 'helper.exe'; BaseName = 'helper'; Path = 'C:\Apps\Demo\helper.exe'; CommandLine = '' },
                [pscustomobject]@{ ProcessId = 2; Name = 'helper.exe'; BaseName = 'helper'; Path = 'C:\Apps\Demo\helper.exe'; CommandLine = '' }
            )
            $rule = [pscustomobject]@{ processNames = @('helper') }
            $matched = @(Get-StayClosedMatchingProcesses -Rule $rule -Snapshot $snapshot -ExcludeIds @(1))
            $matched.Count | Should -Be 1
            $matched[0].ProcessId | Should -Be 2
        }
    }
}

Describe 'Registry-run apply / restore' {
    It 'disables a Run value and restores it with the original kind' {
        $testId = 'test-reg-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $testKey = 'HKCU:\Software\StayClosedTests\' + $testId
        $profilesDir = Join-Path $script:DataRoot 'profiles'
        New-Item -ItemType Directory -Path $profilesDir -Force | Out-Null
        $profilePath = Join-Path $profilesDir "$testId.json"

        $profile = [ordered]@{
            schemaVersion = 1
            id            = $testId
            name          = 'StayClosed Test App'
            app           = @{ processNames = @('StayClosedImaginaryApp') }
            autostart     = @(
                [ordered]@{
                    id           = 'test-run'
                    type         = 'registry-run'
                    key          = $testKey
                    name         = 'ExampleApp'
                    valuePattern = 'ExampleApp\.exe'
                    action       = 'disable'
                }
            )
            cleanup       = @{ quietSeconds = 1; startupTimeoutSeconds = 10; pollSeconds = 1; services = @(); processes = @() }
        }
        $profile | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $profilePath -Encoding UTF8

        try {
            New-Item -Path $testKey -Force | Out-Null
            New-ItemProperty -LiteralPath $testKey -Name 'ExampleApp' -Value 'C:\Apps\ExampleApp.exe --minimized' -PropertyType ExpandString -Force | Out-Null

            $apply = Invoke-StayClosedApply -Profile $testId
            $apply.Success | Should -BeTrue
            $apply.Changed | Should -Be 1
            Test-Path -LiteralPath $apply.BackupFile | Should -BeTrue

            $names = @((Get-Item -LiteralPath $testKey).GetValueNames())
            $names | Should -Not -Contain 'ExampleApp'

            $restore = Invoke-StayClosedRestore -Profile $testId
            $restore.Success | Should -BeTrue
            $value = (Get-Item -LiteralPath $testKey).GetValue('ExampleApp')
            $value | Should -Be 'C:\Apps\ExampleApp.exe --minimized'
            (Get-Item -LiteralPath $testKey).GetValueKind('ExampleApp').ToString() | Should -Be 'ExpandString'
            (Test-Path -LiteralPath $apply.BackupFile) | Should -BeFalse
        }
        finally {
            Remove-Item -LiteralPath $testKey -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $profilePath -Force -ErrorAction SilentlyContinue
        }
    }

    It 'skips a Run value that does not match valuePattern' {
        $testId = 'test-skip-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $testKey = 'HKCU:\Software\StayClosedTests\' + $testId
        $profilesDir = Join-Path $script:DataRoot 'profiles'
        New-Item -ItemType Directory -Path $profilesDir -Force | Out-Null
        $profilePath = Join-Path $profilesDir "$testId.json"

        $profile = [ordered]@{
            id        = $testId
            name      = 'StayClosed Skip Test'
            app       = @{ processNames = @('StayClosedImaginaryApp') }
            autostart = @(
                [ordered]@{
                    id           = 'test-run'
                    type         = 'registry-run'
                    key          = $testKey
                    name         = 'ExampleApp'
                    valuePattern = 'ExampleApp\.exe'
                }
            )
        }
        $profile | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $profilePath -Encoding UTF8

        try {
            New-Item -Path $testKey -Force | Out-Null
            New-ItemProperty -LiteralPath $testKey -Name 'ExampleApp' -Value 'C:\Other\Unrelated.exe' -PropertyType String -Force | Out-Null
            $apply = Invoke-StayClosedApply -Profile $testId
            $apply.Success | Should -BeTrue
            $apply.Changed | Should -Be 0
            (Get-Item -LiteralPath $testKey).GetValue('ExampleApp') | Should -Be 'C:\Other\Unrelated.exe'
            ($apply.Results | Where-Object { $_.RuleId -eq 'test-run' }).Status | Should -Be 'SKIPPED'
        }
        finally {
            Remove-Item -LiteralPath $testKey -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $profilePath -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Launch wrapper and cleanup' {
    It 'launches a short-lived process, waits for exit and cleans up' {
        $testId = 'test-launch-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $profilesDir = Join-Path $script:DataRoot 'profiles'
        New-Item -ItemType Directory -Path $profilesDir -Force | Out-Null
        $profilePath = Join-Path $profilesDir "$testId.json"
        $ping = Join-Path $env:SystemRoot 'System32\ping.exe'

        $profile = [ordered]@{
            id        = $testId
            name      = 'StayClosed Launch Test'
            app       = @{ processNames = @('ping'); pathGlobs = @('%SystemRoot%\System32\ping.exe') }
            launch    = @{ type = 'path'; path = '%SystemRoot%\System32\ping.exe'; arguments = '-n 4 127.0.0.1' }
            autostart = @()
            cleanup   = @{ quietSeconds = 1; startupTimeoutSeconds = 15; pollSeconds = 1; services = @(); processes = @() }
        }
        $profile | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $profilePath -Encoding UTF8

        try {
            $result = Invoke-StayClosedLaunch -Profile $testId
            $result.Success | Should -BeTrue
            $result.Launched | Should -BeTrue
            $result.Reason | Should -Be 'CleanupDone'
            $result.DurationSeconds | Should -BeGreaterThan 0
        }
        finally {
            Remove-Item -LiteralPath $profilePath -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Discovery' {
    It 'returns an empty list for an impossible hint' {
        $found = @(Get-StayClosedDiscovery -Hint 'StayClosedNoSuchThing_9f3c2a')
        $found.Count | Should -Be 0
    }
}

Describe 'Shortcuts' {
    It 'creates a launch shortcut pointing at the CLI' {
        $dest = Join-Path $script:DataRoot 'shortcuts\launch'
        $result = New-StayClosedShortcut -Profile 'claude-desktop' -Destination $dest -Name 'Test Launch.lnk' -Force
        Test-Path -LiteralPath $result.Path | Should -BeTrue
        $result.Mode | Should -Be 'launch'
        $result.Arguments | Should -Match 'stayclosed\.ps1'
        $result.Arguments | Should -Match 'launch "claude-desktop" -Quiet'
        $shell = New-Object -ComObject WScript.Shell
        $lnk = $shell.CreateShortcut($result.Path)
        $lnk.TargetPath | Should -Match 'powershell\.exe$'
        $lnk.Arguments | Should -Be $result.Arguments
    }

    It 'creates a cleanup-only shortcut' {
        $dest = Join-Path $script:DataRoot 'shortcuts\cleanup'
        $result = New-StayClosedShortcut -Profile 'claude-desktop' -Destination $dest -Name 'Test Cleanup.lnk' -CleanupOnly -Force
        Test-Path -LiteralPath $result.Path | Should -BeTrue
        $result.Mode | Should -Be 'cleanup'
        $result.Arguments | Should -Match 'cleanup "claude-desktop" -Quiet'
    }

    It 'accepts an explicit icon path and index' {
        $dest = Join-Path $script:DataRoot 'shortcuts\icon'
        $icon = Join-Path $env:SystemRoot 'System32\shell32.dll,3'
        $result = New-StayClosedShortcut -Profile 'claude-desktop' -Destination $dest -Name 'Test Icon.lnk' -Icon $icon -Force
        $result.IconLocation | Should -Match 'shell32\.dll,3$'
    }
}

Describe 'Startup folder and AppX startup task rules' {
    It 'moves a user Startup item to backup and restores it' {
        $testId = 'test-startup-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $startup = [Environment]::GetFolderPath('Startup')
        $fileName = "StayClosedTest-$testId.lnk"
        $filePath = Join-Path $startup $fileName
        $profilesDir = Join-Path $script:DataRoot 'profiles'
        New-Item -ItemType Directory -Path $profilesDir -Force | Out-Null
        $profilePath = Join-Path $profilesDir "$testId.json"

        $profile = [ordered]@{
            id        = $testId
            name      = 'StayClosed Startup Test'
            app       = @{ processNames = @('StayClosedImaginaryApp') }
            autostart = @(
                [ordered]@{ id = 'startup-item'; type = 'startup-folder'; scope = 'user'; name = $fileName; action = 'disable' }
            )
        }
        $profile | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $profilePath -Encoding UTF8
        Set-Content -LiteralPath $filePath -Value ("stayclosed test " + $testId) -Encoding UTF8

        try {
            $apply = Invoke-StayClosedApply -Profile $testId
            $apply.Success | Should -BeTrue
            $apply.Changed | Should -Be 1
            Test-Path -LiteralPath $filePath | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $apply.BackupDir 'files') | Should -BeTrue

            $restore = Invoke-StayClosedRestore -Profile $testId
            $restore.Success | Should -BeTrue
            Test-Path -LiteralPath $filePath | Should -BeTrue
            (Get-Content -LiteralPath $filePath -Raw) | Should -Match ([regex]::Escape($testId))
        }
        finally {
            Remove-Item -LiteralPath $filePath -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $profilePath -Force -ErrorAction SilentlyContinue
        }
    }

    It 'disables a packaged app startup task and restores the original State' {
        $testId = 'test-appx-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $family = 'StayClosedTest_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $taskId = 'StayClosedTestStartup'
        $base = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'
        $keyPath = "$base\$family\$taskId"
        $profilesDir = Join-Path $script:DataRoot 'profiles'
        New-Item -ItemType Directory -Path $profilesDir -Force | Out-Null
        $profilePath = Join-Path $profilesDir "$testId.json"

        $profile = [ordered]@{
            id        = $testId
            name      = 'StayClosed AppX Task Test'
            app       = @{ processNames = @('StayClosedImaginaryApp') }
            autostart = @(
                [ordered]@{ id = 'appx-task'; type = 'appx-startup-task'; packageFamily = $family; taskId = $taskId; action = 'disable' }
            )
        }
        $profile | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $profilePath -Encoding UTF8
        New-Item -Path $keyPath -Force | Out-Null
        New-ItemProperty -LiteralPath $keyPath -Name State -Value 2 -PropertyType DWord -Force | Out-Null

        try {
            $apply = Invoke-StayClosedApply -Profile $testId
            $apply.Success | Should -BeTrue
            $apply.Changed | Should -Be 1
            [int](Get-ItemProperty -LiteralPath $keyPath).State | Should -Be 0

            $restore = Invoke-StayClosedRestore -Profile $testId
            $restore.Success | Should -BeTrue
            [int](Get-ItemProperty -LiteralPath $keyPath).State | Should -Be 2
        }
        finally {
            Remove-Item -LiteralPath "$base\$family" -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $profilePath -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Missing rules and cleanup' {
    It 'treats missing services, tasks, AppX tasks and Run values as nothing to do' {
        $testId = 'test-missing-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $profilesDir = Join-Path $script:DataRoot 'profiles'
        New-Item -ItemType Directory -Path $profilesDir -Force | Out-Null
        $profilePath = Join-Path $profilesDir "$testId.json"

        $profile = [ordered]@{
            id        = $testId
            name      = 'StayClosed Missing Rules Test'
            app       = @{ processNames = @('StayClosedImaginaryApp') }
            autostart = @(
                [ordered]@{ id = 'run'; type = 'registry-run'; key = 'HKCU:\Software\StayClosedTests\DoesNotExist'; name = 'NoSuchValue' },
                [ordered]@{ id = 'svc'; type = 'service'; serviceName = 'StayClosed_NoSuchService_9f3c'; method = 'scm'; action = 'manual' },
                [ordered]@{ id = 'task'; type = 'scheduled-task'; taskName = 'StayClosed_NoSuchTask_9f3c'; taskPath = '\' },
                [ordered]@{ id = 'appx'; type = 'appx-startup-task'; packageFamily = 'StayClosed_NoSuchPackage_9f3c'; taskId = 'NoSuchStartup' }
            )
            cleanup   = @{
                quietSeconds          = 1
                startupTimeoutSeconds = 10
                pollSeconds           = 1
                services              = @(@{ name = 'StayClosed_NoSuchService_9f3c'; stop = $true; waitSeconds = 2 })
                processes             = @()
            }
        }
        $profile | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $profilePath -Encoding UTF8

        try {
            $apply = Invoke-StayClosedApply -Profile $testId
            $apply.Success | Should -BeTrue
            $apply.Changed | Should -Be 0
            @($apply.Results).Count | Should -Be 4
            @($apply.Results | Where-Object { $_.Status -eq 'SKIPPED' }).Count | Should -BeGreaterThan 0

            $cleanup = Invoke-StayClosedCleanup -Profile $testId
            $cleanup.Success | Should -BeTrue
            $cleanup.AppProcessCount | Should -Be 0
        }
        finally {
            Remove-Item -LiteralPath $profilePath -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'CLI' {
    It 'runs list, status and doctor without errors' {
        $list = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script:CliPath list 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0
        $list | Should -Match 'claude-desktop'

        $status = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script:CliPath status claude-desktop 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0
        $status | Should -Match 'Claude Desktop'

        $doctor = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script:CliPath doctor 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0
        $doctor | Should -Match 'Summary: success=True'
    }

    It 'supports a dry-run apply' {
        $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script:CliPath apply claude-desktop -DryRun 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0
        $out | Should -Match 'dryRun=True'
    }
}
