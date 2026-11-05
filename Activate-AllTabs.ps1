<#
.SYNOPSIS
    Automated tab activator for currently open Windows Terminal tabs.

.DESCRIPTION
    Switches through tabs in Windows Terminal (Ctrl+Alt+1 through N) and sends
    'Import-Module SmartPSTabs -Force; Invoke-SmartPSTabsUpdate -Quiet' to activate
    dynamic styling in already-running tabs silently and reliably.
#>

param(
    [int]$TabCount = 9,
    [int]$DelayMs = 500
)

$wshell = New-Object -ComObject WScript.Shell

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " Activating SmartPSTabs across all open Windows Terminal tabs" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "Focusing Windows Terminal in 2 seconds..." -ForegroundColor Yellow
Start-Sleep -Seconds 2

# Find Windows Terminal process
$wtProc = Get-Process -Name WindowsTerminal -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $wtProc) {
    Write-Warning "Windows Terminal is not currently running."
    exit 1
}

# Focus Windows Terminal window
$wshell.AppActivate($wtProc.Id)
Start-Sleep -Milliseconds $DelayMs

for ($i = 1; $i -le $TabCount; $i++) {
    Write-Host "  -> Activating Tab $i of $TabCount..." -ForegroundColor Cyan
    
    # Send Ctrl+Alt+<Number> to switch directly to tab $i in Windows Terminal
    # (Ctrl+Alt+9 switches to the last tab in Windows Terminal)
    $wshell.AppActivate($wtProc.Id)
    $wshell.SendKeys("^%$i")
    Start-Sleep -Milliseconds $DelayMs
    
    # Send silent forced import and immediate dynamic tab styling
    $activationCmd = "Import-Module SmartPSTabs -Force; Invoke-SmartPSTabsUpdate -Quiet"
    $wshell.SendKeys("$activationCmd~")
    Start-Sleep -Milliseconds $DelayMs
}

Write-Host ""
Write-Host "[+] Finished activating tabs 1 through $TabCount!" -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Cyan
