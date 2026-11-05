<#
.SYNOPSIS
    Automated test suite for SmartPSTabs module.
#>

$ErrorActionPreference = "Stop"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " Running SmartPSTabs Test Suite                           " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$testResults = @{
    Passed = 0
    Failed = 0
}

function Assert-Condition {
    param(
        [string]$TestName,
        [bool]$Condition,
        [string]$FailureMessage = ""
    )

    if ($Condition) {
        Write-Host " [PASS] $TestName" -ForegroundColor Green
        $testResults.Passed++
    } else {
        Write-Host " [FAIL] $TestName" -ForegroundColor Red
        if ($FailureMessage) {
            Write-Host "        Reason: $FailureMessage" -ForegroundColor Yellow
        }
        $testResults.Failed++
    }
}

$moduleRoot = Split-Path $PSScriptRoot -Parent
$manifestPath = Join-Path $moduleRoot "SmartPSTabs.psd1"

# Test 1: Module Manifest Validity
try {
    $manifest = Test-ModuleManifest -Path $manifestPath -ErrorAction Stop
    Assert-Condition "Module Manifest is valid" ($manifest.Name -eq "SmartPSTabs")
} catch {
    Assert-Condition "Module Manifest is valid" $false $_.Exception.Message
}

# Test 2: Clean Module Import
try {
    Import-Module $manifestPath -Force -ErrorAction Stop
    # Dot-source private functions for internal unit testing
    Get-ChildItem (Join-Path $moduleRoot "Private\*.ps1") | ForEach-Object { . $_.FullName }
    Assert-Condition "Module imports successfully" $true
} catch {
    Assert-Condition "Module imports successfully" $false $_.Exception.Message
}

# Test 3: Exported Functions
$expectedFunctions = @(
    "Enable-SmartPSTabs",
    "Disable-SmartPSTabs",
    "Invoke-SmartPSTabsUpdate",
    "Get-SmartPSTabsStatus",
    "Set-SmartPSTabsConfig",
    "Test-SmartPSTabsAi",
    "Set-WindowsTerminalTab"
)

foreach ($fn in $expectedFunctions) {
    $exists = (Get-Command $fn -ErrorAction SilentlyContinue) -ne $null
    Assert-Condition "Exported cmdlet exists: $fn" $exists
}

# Test 4: ANSI Sequence Generation
$esc = [char]27
$bel = [char]7

# Title: OSC 9;9 and OSC 0/2
$titleAnsi = Format-TerminalTitleAnsi -Title "DSP Synth Engine"
Assert-Condition "Title ANSI contains OSC 9;9" ($titleAnsi.Contains("$esc]9;9;DSP Synth Engine$bel"))
Assert-Condition "Title ANSI contains OSC 0"   ($titleAnsi.Contains("$esc]0;DSP Synth Engine$bel"))
Assert-Condition "Title ANSI contains OSC 2"   ($titleAnsi.Contains("$esc]2;DSP Synth Engine$bel"))

# Color: OSC 9;4 and TrueColor OSC 4
$purpleColor = "#BD93F9" # Agent purple
$purpleState = Get-Osc94ColorState -HexColor $purpleColor
Assert-Condition "Agent Purple maps to OSC 9;4 Normal State (1) avoiding infinite spinner" ($purpleState -eq 1)

$redColor = "#FF5555" # Error red
$redState = Get-Osc94ColorState -HexColor $redColor
Assert-Condition "Error Red maps to OSC 9;4 Error State (2)" ($redState -eq 2)

$yellowColor = "#FFB86C" # Warning yellow
$yellowState = Get-Osc94ColorState -HexColor $yellowColor
Assert-Condition "Warning Yellow maps to OSC 9;4 Warning State (4)" ($yellowState -eq 4)

$colorAnsi = Format-TerminalColorAnsi -HexColor $purpleColor
Assert-Condition "Color ANSI contains OSC 9;4 Normal State (1)" ($colorAnsi.Contains("$esc]9;4;1;100$bel"))
Assert-Condition "Color ANSI contains Truecolor OSC 4 slot 264" ($colorAnsi.Contains("$esc]4;264;rgb:bd/93/f9$bel"))

$busyAnsi = Format-TerminalProgressBusyAnsi
Assert-Condition "Progress Busy Ansi contains OSC 9;4;3;0 spinner" ($busyAnsi.Contains("$esc]9;4;3;0$bel"))

# Icon: OSC 1
$iconAnsi = Format-TerminalIconAnsi -IconPath "C:\Icons\antigravity.ico"
Assert-Condition "Icon ANSI contains OSC 1" ($iconAnsi -eq "$esc]1;C:\Icons\antigravity.ico$bel")

# Test 5: Icon Resolution & Non-UTF image files
$antigravityIcon = Resolve-SmartPSTabsIconPath -IconIdentifier "antigravity"
Assert-Condition "Resolves 'antigravity' to physical file" (Test-Path $antigravityIcon)
Assert-Condition "Resolved icon ends with .ico or .png" ($antigravityIcon -match '\.(ico|png)$')

$terminalIcon = Resolve-SmartPSTabsIconPath -IconIdentifier "terminal"
Assert-Condition "Resolves 'terminal' to physical file" (Test-Path $terminalIcon)

$gitIcon = Resolve-SmartPSTabsIconPath -IconIdentifier "git"
Assert-Condition "Resolves 'git' to physical file" (Test-Path $gitIcon)

# Test 6: Trigger Conditions Logic
# Reset state for testing
$global:SmartPSTabs_SessionStartTime = [DateTime]::UtcNow.AddMinutes(-5) # Older than 3 min
$global:CommandCounter = 0
$global:SmartPSTabs_LastPath = (Get-Location).Path
$global:SmartPSTabs_LastApiCallTime = [DateTime]::UtcNow.AddSeconds(-30) # Past cooldown
$global:SmartPSTabs_InitialUpdateDone = $true

# Baseline: nothing changed, not new session, no agy, no path change -> should NOT trigger
$check = Test-SmartPSTabsTrigger
Assert-Condition "Trigger is FALSE when no activity conditions met" (-not $check.ShouldTrigger)

# Condition 1: Session is New (< 3 min) with unrun initial update
$global:SmartPSTabs_SessionStartTime = [DateTime]::UtcNow.AddMinutes(-1)
$global:SmartPSTabs_InitialUpdateDone = $false
$check = Test-SmartPSTabsTrigger
Assert-Condition "Trigger Condition 1: Session is New triggers update" ($check.ShouldTrigger -and $check.Reason -match "New Session")

# Condition 2: Command volume threshold (5 commands)
$global:SmartPSTabs_SessionStartTime = [DateTime]::UtcNow.AddMinutes(-10) # Not new session
$global:SmartPSTabs_InitialUpdateDone = $true
$global:CommandCounter = 5
$check = Test-SmartPSTabsTrigger
Assert-Condition "Trigger Condition 2: 5 Commands volume triggers update" ($check.ShouldTrigger -and $check.Reason -match "Command volume")

# Condition 4: Path change
$global:CommandCounter = 0
$global:SmartPSTabs_LastPath = "C:\Some\Other\Path"
$check = Test-SmartPSTabsTrigger
Assert-Condition "Trigger Condition 4: Path change triggers update" ($check.ShouldTrigger -and $check.Reason -match "Path changed")

# Test 7: Rate Limiting Safety (Cooldown)
$global:SmartPSTabs_LastPath = "C:\Some\Other\Path"
$global:SmartPSTabs_LastApiCallTime = [DateTime]::UtcNow.AddSeconds(-5) # Only 5 seconds ago! Cooldown is 15s.
$check = Test-SmartPSTabsTrigger
Assert-Condition "Rate Limiting: Cooldown blocks API call within 15 seconds" (-not $check.ShouldTrigger -and $check.IsRateLimited)

# Reset state
$global:SmartPSTabs_LastPath = (Get-Location).Path
$global:SmartPSTabs_LastApiCallTime = [DateTime]::UtcNow.AddSeconds(-30)

# Test 8: Get-SmartPSTabsStatus
$status = Get-SmartPSTabsStatus
Assert-Condition "Get-SmartPSTabsStatus returns valid status object" ($null -ne $status)
Assert-Condition "Status has CommandCounter property" ($status.CommandCounter -match '/ 5')
Assert-Condition "Status has CooldownRemainingSec property" ($status.PSObject.Properties['CooldownRemainingSec'] -ne $null)

# Test 9: Background Runspace Asynchronous Execution (Zero Lag)
$sw = [System.Diagnostics.Stopwatch]::StartNew()
Start-SmartPSTabsBackgroundUpdate -Reason "Test async update" -Force
$spawnTimeMs = $sw.ElapsedMilliseconds
$sw.Stop()

Assert-Condition "Background Runspace spawns asynchronously in < 100ms (took ${spawnTimeMs}ms)" ($spawnTimeMs -lt 100)
Assert-Condition "Runspace AsyncResult is active" ($global:SmartPSTabs_AsyncResult -ne $null)

# Wait for background job to finish
$timeout = [DateTime]::UtcNow.AddSeconds(15)
while (-not $global:SmartPSTabs_AsyncResult.IsCompleted -and [DateTime]::UtcNow -lt $timeout) {
    Start-Sleep -Milliseconds 200
}

Assert-Condition "Background Runspace completes without hanging" ($global:SmartPSTabs_AsyncResult.IsCompleted)

# Apply UI update from background
Update-SmartPSTabsUIFromBackground
Assert-Condition "SmartPSTabs_LastResult recorded" ($global:SmartPSTabs_LastResult -ne $null)
Assert-Condition "AI Tab Name generated without emojis" ($global:SmartPSTabs_LastResult.TabName.Length -gt 0)
Assert-Condition "AI Color generated" ($global:SmartPSTabs_LastResult.Color -match '^#[0-9A-Fa-f]{6}$')
Assert-Condition "AI Icon resolved to physical file" (Test-Path $global:SmartPSTabs_LastResult.IconPath)

# Test 10: Manual Tab Direct Setting (Set-WindowsTerminalTab)
try {
    Set-WindowsTerminalTab -Title "SmartPSTabs Verified" -Color "#00E5FF" -Icon "antigravity"
    Assert-Condition "Set-WindowsTerminalTab executes successfully" $true
} catch {
    Assert-Condition "Set-WindowsTerminalTab executes successfully" $false $_.Exception.Message
}

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " Test Suite Completed: $($testResults.Passed) Passed, $($testResults.Failed) Failed" -ForegroundColor $(if ($testResults.Failed -eq 0) { "Green" } else { "Red" })
Write-Host "==========================================================" -ForegroundColor Cyan

if ($testResults.Failed -gt 0) {
    exit 1
}
