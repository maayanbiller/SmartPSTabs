<#
.SYNOPSIS
    Forces an immediate dynamic update of the current Windows Terminal tab.

.PARAMETER Synchronous
    If specified, waits for the AI API response and applies it immediately before returning.
    Default is false (runs asynchronously in the background).
#>
function Invoke-SmartPSTabsUpdate {
    [CmdletBinding()]
    param(
        [switch]$Synchronous,
        [switch]$Quiet
    )

    if (-not $Synchronous) {
        if (-not $Quiet) {
            Write-Verbose "[SmartPSTabs] Spawning background AI update..."
        }
        Start-SmartPSTabsBackgroundUpdate -Reason "Manual user invocation" -Force
    } else {
        if (-not $Quiet) {
            Write-Verbose "[SmartPSTabs] Running synchronous AI update..."
        }

        $loc = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
        if (-not $loc) { $loc = (Get-Location).Path }
        $folderName = Split-Path $loc -Leaf

        $gitInfo = ""
        try {
            if (Test-Path (Join-Path $loc ".git")) {
                $gitBranch = git -C $loc branch --show-current 2>$null
                if ($gitBranch) { $gitInfo = "Git branch: $gitBranch" }
            }
        } catch { }

        $historyItems = Get-History -Count 10 -ErrorAction SilentlyContinue
        $recentCmds = if ($historyItems) { ($historyItems | ForEach-Object { "- $($_.CommandLine)" }) -join "`n" } else { "" }
        $lastCmd = if ($historyItems) { $historyItems[-1].CommandLine } else { "" }
        $iconsDir = Get-SmartPSTabsIconsDirectory

        $config = Get-SmartPSTabsConfigInternal
        $worker = Get-SmartPSTabsAIWorkerScript

        $data = & $worker $config.Provider $config.ApiKey $config.Model $loc $folderName $gitInfo $recentCmds $lastCmd $iconsDir
        if ($data.Success) {
            $finalTitle = Format-SmartPSTabsTitleWithGlyph -Title $data.TabName -IconIdentifier $data.IconPath
            $data.TabName = $finalTitle
            $resolvedIcon = Resolve-SmartPSTabsIconPath -IconIdentifier $data.IconPath

            $global:SmartPSTabs_CurrentTitle = $finalTitle
            $global:SmartPSTabs_CurrentColor = $data.Color
            $global:SmartPSTabs_CurrentIcon  = $resolvedIcon

            Apply-TerminalTabUI -Title $finalTitle -Color $data.Color -CwdPath $loc -IconPath $resolvedIcon -ClearRing

            if ($config.SyncTerminalSettings) {
                $null = Sync-WindowsTerminalProfileIcon -IconPath $resolvedIcon
            }

            $global:SmartPSTabs_LastResult = @{
                Timestamp  = [DateTime]::UtcNow
                TabName    = $data.TabName
                Color      = $data.Color
                IconPath   = $resolvedIcon
                Provider   = $data.Provider
                Model      = $data.Model
                Source     = $data.Source
            }

            if (-not $Quiet) {
                Write-Verbose "[SmartPSTabs] Tab updated: '$($data.TabName)' (Color: $($data.Color), Icon: $(Split-Path $resolvedIcon -Leaf))"
            }
            return $global:SmartPSTabs_LastResult
        } else {
            if (-not $Quiet) {
                Write-Warning "[SmartPSTabs] Update failed: $($data.Error)"
            }
        }
    }
}
