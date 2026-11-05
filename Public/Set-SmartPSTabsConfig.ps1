<#
.SYNOPSIS
    Configures SmartPSTabs settings and persists them across PowerShell sessions.
#>

function Set-SmartPSTabsConfig {
    [CmdletBinding()]
    param(
        [ValidateSet("Auto", "Gemini", "OpenAI")]
        [string]$Provider,

        [string]$ApiKey,

        [string]$Model,

        [int]$CooldownSeconds,

        [bool]$SyncTerminalSettings,

        [switch]$EnableDebug
    )

    $current = Get-SmartPSTabsConfigInternal

    if ($PSBoundParameters.ContainsKey('Provider')) {
        $current.Provider = $Provider
    }
    if ($PSBoundParameters.ContainsKey('ApiKey')) {
        $current.ApiKey = $ApiKey
    }
    if ($PSBoundParameters.ContainsKey('Model')) {
        $current.Model = $Model
    }
    if ($PSBoundParameters.ContainsKey('CooldownSeconds')) {
        $current.CooldownSeconds = $CooldownSeconds
        $global:SmartPSTabs_CooldownSeconds = $CooldownSeconds
    }
    if ($PSBoundParameters.ContainsKey('SyncTerminalSettings')) {
        $current.SyncTerminalSettings = $SyncTerminalSettings
    }
    if ($PSBoundParameters.ContainsKey('EnableDebug')) {
        $current.Debug = [bool]$EnableDebug
    }

    $cfgPath = Get-SmartPSTabsConfigFile
    $json = $current | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText($cfgPath, $json, [System.Text.Encoding]::UTF8)

    Write-Host "[SmartPSTabs] Configuration saved to $cfgPath" -ForegroundColor Green
    return [PSCustomObject]$current
}
