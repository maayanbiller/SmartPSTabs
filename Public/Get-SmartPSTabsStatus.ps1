<#
.SYNOPSIS
    Returns detailed diagnostics and live status of SmartPSTabs.
#>
function Get-SmartPSTabsStatus {
    [CmdletBinding()]
    param()

    Initialize-SmartPSTabsSessionState
    $now = [DateTime]::UtcNow
    $config = Get-SmartPSTabsConfigInternal

    $sessionAge = ($now - $global:SmartPSTabs_SessionStartTime).TotalMinutes
    $cooldownRemaining = 0.0
    if ($global:SmartPSTabs_LastApiCallTime -and $global:SmartPSTabs_LastApiCallTime -gt [DateTime]::MinValue) {
        $timeSinceLastApi = ($now - $global:SmartPSTabs_LastApiCallTime).TotalSeconds
        $remaining = $global:SmartPSTabs_CooldownSeconds - $timeSinceLastApi
        if ($remaining -gt 0) {
            $cooldownRemaining = [Math]::Round([double]$remaining, 1)
        }
    }

    $isRunning = $false
    if ($global:SmartPSTabs_AsyncResult -and -not $global:SmartPSTabs_AsyncResult.IsCompleted) {
        $isRunning = $true
    }

    $curPath = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
    if (-not $curPath) { $curPath = (Get-Location).Path }

    $statusObj = [PSCustomObject]@{
        Enabled               = [bool]$global:SmartPSTabs_Enabled
        SessionAgeMinutes     = [Math]::Round($sessionAge, 2)
        IsNewSessionWindow    = ($sessionAge -le 3.0)
        CommandCounter        = "$($global:CommandCounter) / 5"
        CurrentPath           = $curPath
        LastPath              = $global:SmartPSTabs_LastPath
        LastTriggerReason     = $global:SmartPSTabs_LastTriggerReason
        CooldownRemainingSec  = $cooldownRemaining
        BackgroundJobRunning  = $isRunning
        ActiveProvider        = $config.Provider
        ActiveModel           = if ($config.Model) { $config.Model } else { "(Auto-select)" }
        SyncTerminalSettings  = $config.SyncTerminalSettings
        LastUpdatedTabName    = if ($global:SmartPSTabs_LastResult) { $global:SmartPSTabs_LastResult.TabName } else { "(None yet)" }
        LastAppliedColor      = if ($global:SmartPSTabs_LastResult) { $global:SmartPSTabs_LastResult.Color } else { "(None yet)" }
        LastResolvedIcon      = if ($global:SmartPSTabs_LastResult) { Split-Path $global:SmartPSTabs_LastResult.IconPath -Leaf } else { "(None yet)" }
    }

    return $statusObj
}
