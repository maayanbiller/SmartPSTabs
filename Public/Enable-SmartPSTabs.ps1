<#
.SYNOPSIS
    Enables SmartPSTabs by hooking into the PowerShell prompt function.

.DESCRIPTION
    Safely captures the current prompt function and wraps it with SmartPSTabs trigger
    detection, non-blocking asynchronous UI updates, and title preservation mechanics.
    Silent by default with zero perceptible latency.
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

    # Apply instant local heuristic styling immediately so tab is never unstyled
    try {
        Apply-SmartPSTabsInstantStyling
    } catch { }

    # Hook prompt
    function global:prompt {
        # 1. Execute original prompt FIRST to preserve its formatting and absorb any default title side-effects
        $promptOutput = ""
        try {
            if ($global:SmartPSTabs_OriginalPrompt) {
                $promptOutput = & $global:SmartPSTabs_OriginalPrompt
            } else {
                $promptOutput = "PS $($executionContext.SessionState.Path.CurrentLocation)$('>' * ($nestedPromptLevel + 1)) "
            }
        } catch {
            $promptOutput = "PS > "
        }

        # 2. SmartPSTabs execution: run AFTER original prompt so SmartPSTabs always wins
        if ($global:SmartPSTabs_Enabled) {
            # Check if background AI runspace finished and apply new UI
            try {
                Update-SmartPSTabsUIFromBackground
            } catch { }

            # Re-assert SmartPSTabs title if active, preventing default prompt or conhost from overwriting it
            if ($global:SmartPSTabs_CurrentTitle) {
                try {
                    if ($Host.UI.RawUI.WindowTitle -ne $global:SmartPSTabs_CurrentTitle) {
                        $Host.UI.RawUI.WindowTitle = $global:SmartPSTabs_CurrentTitle
                    }
                    [Console]::Write((Format-TerminalTitleAnsi -Title $global:SmartPSTabs_CurrentTitle))
                } catch { }
            }

            # 3. Check triggers (New session, command volume, agent interaction, path change)
            try {
                $trigger = Test-SmartPSTabsTrigger
                if ($trigger.ShouldTrigger) {
                    Start-SmartPSTabsBackgroundUpdate -Reason $trigger.Reason
                }
            } catch { }
        }

        # 4. Strip any conflicting OSC title sequences from prompt output so rendering cannot override our title
        if ($global:SmartPSTabs_Enabled -and $global:SmartPSTabs_CurrentTitle -and [string]$promptOutput) {
            $promptOutput = [regex]::Replace(
                [string]$promptOutput,
                "\x1b\](0|2|9;9);[^\x07\x1b]*(\x07|\x1b\\)",
                ""
            )
        }

        return $promptOutput
    }

    if (-not $Quiet) {
        Write-Verbose "[SmartPSTabs] Dynamic tab management enabled. Prompt hook active."
    }
}
