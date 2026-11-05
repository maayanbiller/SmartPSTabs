<#
.SYNOPSIS
    Directly updates the active Windows Terminal tab title, color, and working directory using ANSI escape codes.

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
        [string]$Icon,

        [Parameter(Mandatory = $false)]
        [string]$CwdPath,

        [Parameter(Mandatory = $false)]
        [switch]$Quiet,

        [Parameter(Mandatory = $false)]
        [switch]$Unpin
    )

    if ($Unpin) {
        $global:SmartPSTabs_TitlePinned = $false
    }

    $resolvedIcon = ""
    if ($Icon) {
        $resolvedIcon = Resolve-SmartPSTabsIconPath -IconIdentifier $Icon
    }

    if (-not $CwdPath) {
        $CwdPath = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
        if (-not $CwdPath) { $CwdPath = (Get-Location).Path }
    }

    if (-not [string]::IsNullOrEmpty($Title)) {
        $finalTitle = Format-SmartPSTabsTitleWithGlyph -Title $Title -IconIdentifier $Icon
        $Title = $finalTitle
        $global:SmartPSTabs_CurrentTitle = $finalTitle
        if (-not $Unpin) {
            $global:SmartPSTabs_TitlePinned = $true
        }
    }

    if (-not [string]::IsNullOrEmpty($Color)) {
        $global:SmartPSTabs_CurrentColor = $Color
    }

    if (-not [string]::IsNullOrEmpty($resolvedIcon)) {
        $global:SmartPSTabs_CurrentIcon = $resolvedIcon
    }

    Apply-TerminalTabUI -Title $Title -Color $Color -CwdPath $CwdPath -IconPath $resolvedIcon -ClearRing

    $config = Get-SmartPSTabsConfigInternal
    if ($config.SyncTerminalSettings -and $resolvedIcon) {
        $null = Sync-WindowsTerminalProfileIcon -IconPath $resolvedIcon
    }

    if (-not $Quiet) {
        Write-Host "[SmartPSTabs] Applied tab styling: Title='$Title', Color='$Color', Icon='$resolvedIcon'" -ForegroundColor Green
    }
}
