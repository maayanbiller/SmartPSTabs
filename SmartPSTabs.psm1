<#
.SYNOPSIS
    SmartPSTabs - AI-Powered Dynamic Tabs for Windows Terminal.

.DESCRIPTION
    Dynamically updates your Windows Terminal tab's title, color, and icon using Cloud AI
    APIs (Google Gemini or OpenAI) asynchronously via background Runspaces without terminal lag.
#>

$privateDir = Join-Path $PSScriptRoot "Private"
$publicDir  = Join-Path $PSScriptRoot "Public"

# Load Private Helper Modules
$privateScripts = @(
    "Config.ps1",
    "AIProviders.ps1",
    "TerminalAnsi.ps1",
    "IconHelper.ps1",
    "Triggers.ps1",
    "RunspaceWorker.ps1"
)

foreach ($script in $privateScripts) {
    $scriptPath = Join-Path $privateDir $script
    if (Test-Path $scriptPath) {
        . $scriptPath
    } else {
        Write-Error "Required private script not found: $scriptPath"
    }
}

# Load Public Cmdlets
$publicScripts = @(
    "Enable-SmartPSTabs.ps1",
    "Disable-SmartPSTabs.ps1",
    "Invoke-SmartPSTabsUpdate.ps1",
    "Get-SmartPSTabsStatus.ps1",
    "Set-SmartPSTabsConfig.ps1",
    "Test-SmartPSTabsAi.ps1",
    "Set-WindowsTerminalTab.ps1",
    "agy.ps1"
)

foreach ($script in $publicScripts) {
    $scriptPath = Join-Path $publicDir $script
    if (Test-Path $scriptPath) {
        . $scriptPath
    } else {
        Write-Error "Required public script not found: $scriptPath"
    }
}

# Export Public Functions
Export-ModuleMember -Function @(
    "Enable-SmartPSTabs",
    "Disable-SmartPSTabs",
    "Invoke-SmartPSTabsUpdate",
    "Get-SmartPSTabsStatus",
    "Set-SmartPSTabsConfig",
    "Test-SmartPSTabsAi",
    "Set-WindowsTerminalTab",
    "agy"
)

# Initialize UTF-8 Console and Stream Encoding
Initialize-SmartPSTabsEncoding

# Initialize Session State on Import
Initialize-SmartPSTabsSessionState

# Automatically enable prompt hook silently upon import
Enable-SmartPSTabs -Quiet
