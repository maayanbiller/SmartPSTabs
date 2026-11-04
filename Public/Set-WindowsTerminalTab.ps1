<#
.SYNOPSIS
    Directly updates the active Windows Terminal tab title, color, and icon using ANSI escape codes.

.EXAMPLE
    Set-WindowsTerminalTab -Title "Audio DSP" -Color "#00E5FF" -Icon "antigravity"
#>
function Set-WindowsTerminalTab {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [string]$Title,

        [Parameter(Mandatory = $false)]
        [string]$Color,

        [Parameter(Mandatory = $false)]
        [string]$Icon
    )

    $resolvedIcon = ""
    if ($Icon) {
        $resolvedIcon = Resolve-SmartPSTabsIconPath -IconIdentifier $Icon
    }

    Apply-TerminalTabUI -Title $Title -Color $Color -IconPath $resolvedIcon

    $config = Get-SmartPSTabsConfigInternal
    if ($config.SyncTerminalSettings -and $resolvedIcon) {
        $null = Sync-WindowsTerminalProfileIcon -IconPath $resolvedIcon
    }

    Write-Host "[SmartPSTabs] Applied tab styling: Title='$Title', Color='$Color', Icon='$resolvedIcon'" -ForegroundColor Green
}
