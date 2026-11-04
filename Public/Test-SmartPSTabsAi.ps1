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
        $colorAnsi = Format-TerminalColorAnsi -HexColor $result.Color
        $iconAnsi = Format-TerminalIconAnsi -IconPath $resolvedIcon

        Write-Host "--- Generated Windows Terminal ANSI Sequences ---" -ForegroundColor Yellow
        Write-Host "Title (OSC 9;9 & OSC 0/2) : [ESC]]9;9;$($result.TabName)[BEL]..." -ForegroundColor Gray
        Write-Host "Color (OSC 9;4 & TrueColor): [ESC]]9;4;$((Get-Osc94ColorState -HexColor $result.Color));100[BEL]..." -ForegroundColor Gray
        Write-Host "Icon (OSC 1)              : [ESC]]1;$resolvedIcon[BEL]" -ForegroundColor Gray
        Write-Host "Resolved Icon File        : $resolvedIcon (Exists: $(Test-Path $resolvedIcon))" -ForegroundColor Gray
    }

    return $result
}
