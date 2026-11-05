# Module manifest for module 'SmartPSTabs'

@{
    RootModule = 'SmartPSTabs.psm1'
    ModuleVersion = '1.0.0'
    CompatiblePSEditions = @('Desktop', 'Core')
    GUID = 'e9f42b82-74c1-4b13-8a39-c5c829da805e'
    Author = 'Antigravity / Google Deepmind'
    CompanyName = 'SmartPSTabs'
    Copyright = '(c) 2026. All rights reserved.'
    Description = 'PowerShell module for Windows Terminal that dynamically updates tab title, color, and icon via Cloud AI APIs (Google Gemini or OpenAI) using asynchronous background runspaces.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Enable-SmartPSTabs',
        'Disable-SmartPSTabs',
        'Invoke-SmartPSTabsUpdate',
        'Get-SmartPSTabsStatus',
        'Set-SmartPSTabsConfig',
        'Test-SmartPSTabsAi',
        'Set-WindowsTerminalTab',
        'agy'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
    PrivateData = @{
        PSData = @{
            Tags = @('WindowsTerminal', 'AI', 'Gemini', 'OpenAI', 'Tabs', 'Productivity', 'Theme')
            ProjectUri = 'https://github.com/maaya/SmartPSTabs'
        }
    }
}
