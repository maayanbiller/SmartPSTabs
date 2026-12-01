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

    if ($global:SmartPSTabs_Enabled -and (Test-Path Function:\prompt)) {
        return
    }

    # Capture original prompt function if not already saved
    if (-not $global:SmartPSTabs_OriginalPrompt) {
        if (Test-Path Function:\prompt) {
            $global:SmartPSTabs_OriginalPrompt = (Get-Item Function:\prompt).ScriptBlock
        } else {
            $global:SmartPSTabs_OriginalPrompt = { "PS $($executionContext.SessionState.Path.CurrentLocation)$('>' * ($nestedPromptLevel + 1)) " }
        }
    }

    Initialize-SmartPSTabsSessionState
    $global:SmartPSTabs_Enabled = $true

    # Apply instant local heuristic styling immediately for interactive consoles
    $isRedirected = $false
    try { $isRedirected = [Console]::IsOutputRedirected } catch { }
    if (-not $isRedirected) {
        try {
            Apply-SmartPSTabsInstantStyling
        } catch { }
    }

    # Hook prompt
    function global:prompt {
        $savedExitCode = $global:LASTEXITCODE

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

            $currentPath = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
            if (-not $currentPath) { $currentPath = (Get-Location).Path }

            # AGY Exit Safety Net: if Ctrl+C/Esc bypassed agy's finally block, reset AGY state at the next prompt
            if (($global:SmartPSTabs_IsAgySession -eq $true) -or
                ($env:SMARTPSTABS_IS_AGY -eq "1") -or
                ((-not $global:SmartPSTabs_TitlePinned) -and ($global:SmartPSTabs_CurrentTitle -match '^AGY:') -and ($currentPath -notmatch '(?i)[\\/](\.gemini|\.antigravity|antigravity-cli|brain)[\\/]?')) ) {
                $global:SmartPSTabs_IsAgySession = $false
                $env:SMARTPSTABS_IS_AGY = "0"
                $global:SmartPSTabs_CurrentTitle = ""
                $global:SmartPSTabs_CurrentColor = ""
                try {
                    Apply-SmartPSTabsInstantStyling
                } catch { }
            } elseif (($currentPath -ne $global:SmartPSTabs_LastStyledPath) -and (-not $global:SmartPSTabs_TitlePinned)) {
                # Instant workspace update (< 1ms), bypassing the 15s AI cooldown on directory change
                try {
                    Apply-SmartPSTabsInstantStyling
                } catch { }
                $global:SmartPSTabs_LastStyledPath = $currentPath
            }

            # Guaranteed progress clearing: ensure OSC 9;4 progress ring is cleared whenever user is at prompt
            try {
                [Console]::Write((Format-ClearTerminalProgressAnsi))
            } catch { }

            # Always re-assert BOTH title and tab color so tabs never lose styling over time
            if ($global:SmartPSTabs_CurrentTitle) {
                try {
                    if ($Host.UI.RawUI.WindowTitle -ne $global:SmartPSTabs_CurrentTitle) {
                        $Host.UI.RawUI.WindowTitle = $global:SmartPSTabs_CurrentTitle
                    }
                    [Console]::Write((Format-TerminalTitleAnsi -Title $global:SmartPSTabs_CurrentTitle))
                } catch { }
            }
            if ($global:SmartPSTabs_CurrentColor) {
                try {
                    [Console]::Write((Format-TerminalTabColorAnsi -HexColor $global:SmartPSTabs_CurrentColor))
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

        # Restore last exit code
        $global:LASTEXITCODE = $savedExitCode

        return $promptOutput
    }

    if (-not $Quiet) {
        Write-Verbose "[SmartPSTabs] Dynamic tab management enabled. Prompt hook active."
    }
}
