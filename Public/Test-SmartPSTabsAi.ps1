<#
.SYNOPSIS
    Tests the Cloud AI API connection and displays generated JSON decisions and ANSI codes.
#>
function Test-SmartPSTabsAi {
    [CmdletBinding()]
    param(
        [string]$Provider,
        [string]$ApiKey,
        [string]$Model
    )

    $config = Get-SmartPSTabsConfigInternal
    $p = if ($Provider) { $Provider } else { $config.Provider }
    $k = if ($ApiKey) { $ApiKey } else { $config.ApiKey }
    $m = if ($Model) { $Model } else { $config.Model }

    $loc = (Get-Location).Path
    $folder = Split-Path $loc -Leaf
    $gitInfo = ""
    try {
        if (Test-Path (Join-Path $loc ".git")) {
            $b = git -C $loc branch --show-current 2>$null
            if ($b) { $gitInfo = "Git branch: $b" }
        }
    } catch { }

    $historyItems = Get-History -Count 5 -ErrorAction SilentlyContinue
    $recentCmds = if ($historyItems) { ($historyItems | ForEach-Object { "- $($_.CommandLine)" }) -join "`n" } else { "- Get-Process" }
    $lastCmd = if ($historyItems) { $historyItems[-1].CommandLine } else { "Get-Process" }
    $iconsDir = Get-SmartPSTabsIconsDirectory

    Write-Host "==========================================================" -ForegroundColor Cyan
    Write-Host " Testing SmartPSTabs Cloud AI Generation " -ForegroundColor Cyan
    Write-Host "==========================================================" -ForegroundColor Cyan
    Write-Host "Provider: $p"
    Write-Host "Path:     $loc"
    Write-Host "Calling AI API..." -ForegroundColor DarkGray

    $worker = Get-SmartPSTabsAIWorkerScript
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $result = & $worker $p $k $m $loc $folder $gitInfo $recentCmds $lastCmd $iconsDir
    $sw.Stop()

    Write-Host "Response received in $($sw.ElapsedMilliseconds)ms" -ForegroundColor Green
    Write-Host ""
    Write-Host "--- AI Decision Result ---" -ForegroundColor Yellow
    $result | Format-List

    if ($result.Success) {
        $resolvedIcon = Resolve-SmartPSTabsIconPath -IconIdentifier $result.IconPath
        $titleAnsi = Format-TerminalTitleAnsi -Title $result.TabName
        $cwdAnsi = Format-TerminalCwdAnsi -Path $loc
        $colorAnsi = Format-TerminalTabColorAnsi -HexColor $result.Color

        Write-Host "--- Generated Windows Terminal ANSI Sequences ---" -ForegroundColor Yellow
        Write-Host "Title (OSC 0 & OSC 2)     : [ESC]]0;$($result.TabName)[BEL][ESC]]2;$($result.TabName)[BEL]" -ForegroundColor Gray
        Write-Host "CWD Tracking (OSC 9;9)    : [ESC]]9;9;$loc[BEL]" -ForegroundColor Gray
        Write-Host "Tab Color (OSC 4 slot 264): [ESC]]4;264;rgb:...[BEL]" -ForegroundColor Gray
        Write-Host "Resolved Icon File        : $resolvedIcon (Exists: $(Test-Path $resolvedIcon))" -ForegroundColor Gray
    }

    return $result
}
