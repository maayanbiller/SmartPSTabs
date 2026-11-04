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
        [switch]$Synchronous
    )

    if (-not $Synchronous) {
        Write-Host "[SmartPSTabs] Spawning background AI update..." -ForegroundColor Cyan
        Start-SmartPSTabsBackgroundUpdate -Reason "Manual user invocation" -Force
    } else {
        Write-Host "[SmartPSTabs] Running synchronous AI update..." -ForegroundColor Cyan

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
            $resolvedIcon = Resolve-SmartPSTabsIconPath -IconIdentifier $data.IconPath
            Apply-TerminalTabUI -Title $data.TabName -Color $data.Color -IconPath $resolvedIcon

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

            Write-Host "[SmartPSTabs] Tab updated: '$($data.TabName)' (Color: $($data.Color), Icon: $(Split-Path $resolvedIcon -Leaf))" -ForegroundColor Green
            return $global:SmartPSTabs_LastResult
        } else {
            Write-Warning "[SmartPSTabs] Update failed: $($data.Error)"
        }
    }
}
