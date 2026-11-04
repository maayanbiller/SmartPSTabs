<#
.SYNOPSIS
    Disables SmartPSTabs and restores the original PowerShell prompt function.
#>
function Disable-SmartPSTabs {
    [CmdletBinding()]
    param(
        [switch]$ResetTab
    )

    $global:SmartPSTabs_Enabled = $false

    # Restore original prompt function
    if ($global:SmartPSTabs_OriginalPrompt) {
        $Function:global:prompt = $global:SmartPSTabs_OriginalPrompt
        $global:SmartPSTabs_OriginalPrompt = $null
    }

    # Cancel any background runspace in-flight
    if ($global:SmartPSTabs_PowerShellInstance) {
        try {
            $global:SmartPSTabs_PowerShellInstance.Dispose()
        } catch { }
        $global:SmartPSTabs_PowerShellInstance = $null
        $global:SmartPSTabs_AsyncResult = $null
    }

    if ($ResetTab) {
        # Clear progress bar color and reset title
        [Console]::Write((Format-ClearTerminalColorAnsi))
        $loc = (Get-Location).Path
        Apply-TerminalTabUI -Title "Windows PowerShell" -Color "" -IconPath ""
    }

    Write-Host "[SmartPSTabs] Disabled. Original prompt restored." -ForegroundColor Yellow
}
