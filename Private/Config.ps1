<#
.SYNOPSIS
    Configuration storage, encoding initialization, and path management for SmartPSTabs.
#>

function Initialize-SmartPSTabsEncoding {
    <#
    .SYNOPSIS
        Safely configures UTF-8 encoding across .NET and PowerShell streams to ensure
        Unicode and international paths (such as Hebrew OneDrive folders) render without mangling.
    #>
    try {
        if ([Console]::OutputEncoding.CodePage -ne 65001) {
            [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        }
    } catch { }

    try {
        if ($global:OutputEncoding.CodePage -ne 65001) {
            $global:OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        }
    } catch { }

    try {
        if ([Console]::InputEncoding.CodePage -ne 65001) {
            [Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
        }
    } catch { }
}

function Get-SmartPSTabsUserDirectory {
    <#
    .SYNOPSIS
        Resolves the root user profile directory reliably without hardcoding or OneDrive mangling.
    #>
    $userHome = if ($env:USERPROFILE) { $env:USERPROFILE } elseif ($HOME) { $HOME } else { [Environment]::GetFolderPath('UserProfile') }
    return $userHome
}

function Get-SmartPSTabsConfigFile {
    $userDir = Get-SmartPSTabsUserDirectory
    $dir = Join-Path $userDir ".smartpstabs"
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return Join-Path $dir "config.json"
}

function Get-SmartPSTabsConfigInternal {
    Initialize-SmartPSTabsEncoding

    $cfgPath = Get-SmartPSTabsConfigFile
    $defaultConfig = @{
        Provider             = "Auto"
        ApiKey               = ""
        Model                = ""
        CooldownSeconds      = 15
        SyncTerminalSettings = $true
        Debug                = $false
    }

    if (Test-Path -LiteralPath $cfgPath) {
        try {
            $rawJson = [System.IO.File]::ReadAllText($cfgPath, [System.Text.Encoding]::UTF8)
            $saved = $rawJson | ConvertFrom-Json
            if ($saved.Provider) { $defaultConfig.Provider = $saved.Provider }
            if ($saved.ApiKey) { $defaultConfig.ApiKey = $saved.ApiKey }
            if ($saved.Model) { $defaultConfig.Model = $saved.Model }
            if ($saved.CooldownSeconds) { $defaultConfig.CooldownSeconds = [int]$saved.CooldownSeconds }
            if ($null -ne $saved.SyncTerminalSettings) { $defaultConfig.SyncTerminalSettings = [bool]$saved.SyncTerminalSettings }
            if ($null -ne $saved.Debug) { $defaultConfig.Debug = [bool]$saved.Debug }
        } catch { }
    }

    # Override CooldownSeconds in global if present
    if ($defaultConfig.CooldownSeconds) {
        $global:SmartPSTabs_CooldownSeconds = $defaultConfig.CooldownSeconds
    }

    return $defaultConfig
}
