@{
    RootModule           = 'StayClosed.psm1'
    ModuleVersion        = '0.1.0'
    GUID                 = '0f1be01d-89a7-489e-b8bd-2dfa85a21d9f'
    Author               = 'StayClosed contributors'
    CompanyName          = 'StayClosed'
    Copyright            = '(c) 2026 StayClosed contributors. MIT License.'
    Description          = 'Keep selected Windows apps from auto-starting and clean up background leftovers after they exit.'
    PowerShellVersion    = '5.1'
    FunctionsToExport    = @(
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
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags       = @('windows', 'autostart', 'background', 'privacy', 'powershell')
            LicenseUri = 'https://opensource.org/licenses/MIT'
        }
    }
}
