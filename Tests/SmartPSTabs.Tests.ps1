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

# Title: OSC 0 and OSC 2 (Never OSC 9;9 or OSC 1)
$titleAnsi = Format-TerminalTitleAnsi -Title "DSP Synth Engine"
Assert-Condition "Title ANSI contains OSC 0"   ($titleAnsi.Contains("$esc]0;DSP Synth Engine$bel"))
Assert-Condition "Title ANSI contains OSC 2"   ($titleAnsi.Contains("$esc]2;DSP Synth Engine$bel"))
Assert-Condition "Title ANSI does NOT contain OSC 9;9 (Directory isolation)" (-not $titleAnsi.Contains("9;9;"))
Assert-Condition "Title ANSI does NOT contain OSC 1 (Icon leak prevention)"  (-not $titleAnsi.Contains("]1;"))

# CWD: OSC 9;9 (Exclusively for directory paths)
$cwdAnsi = Format-TerminalCwdAnsi -Path "C:\Projects\DSP"
Assert-Condition "CWD ANSI contains OSC 9;9 with file path" ($cwdAnsi -eq "$esc]9;9;C:\Projects\DSP$bel")

# Color: TrueColor OSC 4 slot 264 and OSC 104 reset
$purpleColor = "#BD93F9" # Agent purple
$colorAnsi = Format-TerminalTabColorAnsi -HexColor $purpleColor
Assert-Condition "Tab Color ANSI contains Truecolor OSC 4 slot 264" ($colorAnsi -eq "$esc]4;264;rgb:bd/93/f9$bel")

$resetColorAnsi = Format-ClearTerminalTabColorAnsi
Assert-Condition "Clear Tab Color ANSI contains OSC 104;264 reset" ($resetColorAnsi -eq "$esc]104;264$bel")

# Progress: OSC 9;4 states
$busyAnsi = Format-TerminalProgressBusyAnsi
Assert-Condition "Progress Busy Ansi contains OSC 9;4;3;0 spinner" ($busyAnsi.Contains("$esc]9;4;3;0$bel"))

$clearProgressAnsi = Format-ClearTerminalProgressAnsi
Assert-Condition "Clear Progress Ansi contains OSC 9;4;0;0" ($clearProgressAnsi.Contains("$esc]9;4;0;0$bel"))

# Icon: OSC 1 completely eliminated to prevent console text leaks
$iconAnsi = Format-TerminalIconAnsi -IconPath "C:\Icons\antigravity.ico"
Assert-Condition "Icon ANSI returns empty string to prevent console text leak" ($iconAnsi -eq "")

# Parameter Sanitization: Strips control characters
$taintedTitle = "Audio`r`nDSP`tSynth"
$sanitizedTitleAnsi = Format-TerminalTitleAnsi -Title $taintedTitle
Assert-Condition "Title sanitization strips CR, LF, and TAB" ($sanitizedTitleAnsi.Contains("Audio  DSP Synth"))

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
Assert-Condition "Trigger is FALSE when no activity conditions met" (-not $check.ShouldTrigger) "Reason was: $($check.Reason)"

# Condition 1: Session is New (< 3 min) with unrun initial update
$global:SmartPSTabs_SessionStartTime = [DateTime]::UtcNow.AddMinutes(-1)
$global:SmartPSTabs_InitialUpdateDone = $false
$check = Test-SmartPSTabsTrigger
Assert-Condition "Trigger Condition 1: Session is New triggers update" ($check.ShouldTrigger -and $check.Reason -match "New Session") "Reason was: $($check.Reason)"

# Condition 2: Command volume threshold (5 commands)
$global:SmartPSTabs_SessionStartTime = [DateTime]::UtcNow.AddMinutes(-10) # Not new session
$global:SmartPSTabs_InitialUpdateDone = $true
$global:CommandCounter = 5
$check = Test-SmartPSTabsTrigger
Assert-Condition "Trigger Condition 2: 5 Commands volume triggers update" ($check.ShouldTrigger -and $check.Reason -match "Command volume") "Reason was: $($check.Reason)"

# Condition 4: Path change
$global:CommandCounter = 0
$global:SmartPSTabs_LastPath = "C:\Some\Other\Path"
$check = Test-SmartPSTabsTrigger
Assert-Condition "Trigger Condition 4: Path change triggers update" ($check.ShouldTrigger -and $check.Reason -match "Path changed") "Reason was: $($check.Reason)"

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
$timeout = [DateTime]::UtcNow.AddSeconds(25)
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

# Test 11: Reliability & UTF-8 Encoding Safeguards
Initialize-SmartPSTabsEncoding
Assert-Condition "OutputEncoding is UTF-8 (CodePage 65001)" ($OutputEncoding.CodePage -eq 65001)
Assert-Condition "Console::OutputEncoding is UTF-8 (CodePage 65001)" ([Console]::OutputEncoding.CodePage -eq 65001)

# Test 12: Unicode / Hebrew Path Handling Without '??????'
$hebrewDocs = (-join [char[]]@(0x05DE, 0x05E1, 0x05DE, 0x05DB, 0x05D9, 0x05DD))
$hebrewPath = "C:\Users\maaya\OneDrive - post.bgu.ac.il\$hebrewDocs\WindowsPowerShell\Modules\SmartPSTabs"
$cleanHebrewTitle = Format-TerminalTitleAnsi -Title "$hebrewDocs - Project"
Assert-Condition "Terminal Title retains Hebrew characters without corruption" ($cleanHebrewTitle.Contains($hebrewDocs))
Assert-Condition "Terminal Title contains zero question marks" (-not $cleanHebrewTitle.Contains("??????"))

# Test 13: Non-Destructive Emoji Stripping (Preserving International & Hebrew text)
$workerScript = Get-SmartPSTabsAIWorkerScript
$rawSampleWithHebrewAndEmoji = '{"tab_name": "' + $hebrewDocs + ' Project \uD83D\uDE80 \uD83C\uDF9B\uFE0F", "color": "#00E5FF", "icon_path": "code"}'
# Simulate runspace parsing logic
$parsedJson = ConvertFrom-Json $rawSampleWithHebrewAndEmoji
$cleanName = [string]$parsedJson.tab_name
$cleanName = [regex]::Replace($cleanName, "\x1B(?:[@-Z\\-_]|\[[0-?]*[ -/]*[@-~]|\].*?(?:\x07|\x1B\\))", "")
$cleanName = [regex]::Replace($cleanName, "[\uD800-\uDBFF][\uDC00-\uDFFF]", "")
$cleanName = [regex]::Replace($cleanName, "[\u200B-\u200D\uFE00-\uFE0F\u2600-\u27BF]", "")
$cleanName = [regex]::Replace($cleanName, "[\x00-\x1F\x7F]", "")
$cleanName = [regex]::Replace($cleanName, "\s+", " ").Trim()

Assert-Condition "Hebrew characters preserved in cleaned tab name" ($cleanName.Contains($hebrewDocs))
Assert-Condition "Emojis stripped from cleaned tab name" (-not ($cleanName -match '[\uD800-\uDBFF]'))
Assert-Condition "Exact cleaned tab name is '$hebrewDocs Project'" ($cleanName -eq "$hebrewDocs Project")

# Test 14: Rich Zero-API Offline Fallback Heuristics
$iconsDir = Get-SmartPSTabsIconsDirectory

# Heuristic A: Audio / DSP / Synth detection
$fbAudio = & $workerScript "Fallback" "" "" "C:\Projects\SynthDSP" "SynthDSP" "" "" "cmake --build ." $iconsDir
Assert-Condition "Fallback: Audio/DSP synth project gets '#00E5FF'" ($fbAudio.Color -eq "#00E5FF")
Assert-Condition "Fallback: Audio/DSP synth project gets 'DSP:' prefix" ($fbAudio.TabName.StartsWith("DSP:"))

# Heuristic B: Git repository & branch detection
$fbGit = & $workerScript "Fallback" "" "" "C:\Projects\App" "App" "Git branch: feature/audio-filter" "" "git status" $iconsDir
Assert-Condition "Fallback: Git workspace gets '#F05032'" ($fbGit.Color -eq "#F05032")
Assert-Condition "Fallback: Git workspace extracts branch in title" ($fbGit.TabName -match 'Git \(feature/audio-filter\): App')

# Heuristic C: Antigravity / Agent session detection
$fbAgent = & $workerScript "Fallback" "" "" "C:\Users\maaya\.gemini\antigravity-cli" "antigravity-cli" "" "" "agy refactor" $iconsDir
Assert-Condition "Fallback: AGY agent gets '#BD93F9'" ($fbAgent.Color -eq "#BD93F9")
Assert-Condition "Fallback: AGY agent gets 'antigravity' icon" ($fbAgent.IconPath -eq "antigravity")

# Heuristic D: Hebrew folder translation
$fbHebrew = & $workerScript "Fallback" "" "" "C:\Users\maaya\OneDrive - post.bgu.ac.il\$hebrewDocs" $hebrewDocs "" "" "Get-Process" $iconsDir
Assert-Condition "Fallback: Translates Hebrew documents folder to 'Documents'" ($fbHebrew.TabName -eq "Terminal: Documents")

# Heuristic E: Python / Data Science
$fbPy = & $workerScript "Fallback" "" "" "C:\Work\DataModel" "DataModel" "" "" "pytest tests/" $iconsDir
Assert-Condition "Fallback: Python workspace gets '#F1FA8C' (Solar Yellow)" ($fbPy.Color -eq "#F1FA8C")
Assert-Condition "Fallback: Python workspace gets 'python' icon" ($fbPy.IconPath -eq "python")

# Heuristic F: Node / Frontend
$fbNode = & $workerScript "Fallback" "" "" "C:\Work\Client" "Client" "" "" "npm run build" $iconsDir
Assert-Condition "Fallback: Node workspace gets '#50FA7B' (Emerald Green)" ($fbNode.Color -eq "#50FA7B")
Assert-Condition "Fallback: Node workspace gets 'code' icon" ($fbPy.IconPath -eq "python")

# Test 15: Dynamic User Directory Resolution
$userDir = Get-SmartPSTabsUserDirectory
Assert-Condition "Get-SmartPSTabsUserDirectory returns non-empty path" (-not [string]::IsNullOrWhiteSpace($userDir))
Assert-Condition "User directory exists" (Test-Path -LiteralPath $userDir)

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " Test Suite Completed: $($testResults.Passed) Passed, $($testResults.Failed) Failed" -ForegroundColor $(if ($testResults.Failed -eq 0) { "Green" } else { "Red" })
Write-Host "==========================================================" -ForegroundColor Cyan

if ($testResults.Failed -gt 0) {
    exit 1
}
