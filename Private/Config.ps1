<#
.SYNOPSIS
    Configuration storage and retrieval for SmartPSTabs.
#>

function Get-SmartPSTabsConfigFile {
    $dir = Join-Path $HOME ".smartpstabs"
    if (-not (Test-Path $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return Join-Path $dir "config.json"
}

function Get-SmartPSTabsConfigInternal {
    $cfgPath = Get-SmartPSTabsConfigFile
    $defaultConfig = @{
        Provider             = "Auto"
        ApiKey               = ""
        Model                = ""
        CooldownSeconds      = 15
        SyncTerminalSettings = $true
        Debug                = $false
    }

    if (Test-Path $cfgPath) {
        try {
            $saved = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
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
