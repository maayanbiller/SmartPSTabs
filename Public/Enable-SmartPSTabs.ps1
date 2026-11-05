<#
.SYNOPSIS
    Enables SmartPSTabs by hooking into the PowerShell prompt function.

.DESCRIPTION
    Safely captures the current prompt function and wraps it with SmartPSTabs trigger
    detection and non-blocking asynchronous UI updates.
#>
function Enable-SmartPSTabs {
    [CmdletBinding()]
    param(
        [switch]$Quiet
    )

    if ($global:SmartPSTabs_Enabled) {
        return
    }

    # Capture original prompt function if not already saved
    if (-not $global:SmartPSTabs_OriginalPrompt) {
        if (Test-Path Function:\global:prompt) {
            $global:SmartPSTabs_OriginalPrompt = $Function:global:prompt
        } else {
            $global:SmartPSTabs_OriginalPrompt = { "PS $($executionContext.SessionState.Path.CurrentLocation)$('>' * ($nestedPromptLevel + 1)) " }
        }
    }

    Initialize-SmartPSTabsSessionState
    $global:SmartPSTabs_Enabled = $true

    # Hook prompt
    function global:prompt {
        # 1. Update terminal UI asynchronously if background job finished
        if ($global:SmartPSTabs_Enabled) {
            Update-SmartPSTabsUIFromBackground

            # 2. Check triggers (New session, command volume, agent interaction, path change)
            $trigger = Test-SmartPSTabsTrigger
            if ($trigger.ShouldTrigger) {
                Start-SmartPSTabsBackgroundUpdate -Reason $trigger.Reason
            }
        }

        # 3. Call original prompt to maintain all existing custom prompt formatting
        if ($global:SmartPSTabs_OriginalPrompt) {
            & $global:SmartPSTabs_OriginalPrompt
        } else {
            "PS $($executionContext.SessionState.Path.CurrentLocation)$('>' * ($nestedPromptLevel + 1)) "
        }
    }

    if (-not $Quiet) {
        Write-Host "[SmartPSTabs] Dynamic tab management enabled. Prompt hook active." -ForegroundColor Cyan
    }
}
