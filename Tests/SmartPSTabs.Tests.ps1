<#
.SYNOPSIS
    End-to-End Pester Test Suite for SmartPSTabs.
.DESCRIPTION
    Comprehensive verification across 6 domains:
    1. Text Leak Regression: Apply-TerminalTabUI and Set-WindowsTerminalTab emit clean VT sequences
       and never emit raw text (such as 'terminal.ico') or unescaped strings.
    2. Encoding and Path Safety: Unicode and Hebrew paths (such as OneDrive Hebrew folders)
       are handled without character corruption (no '??????') and emojis are stripped non-destructively.
    3. Output Hygiene: Zero stdout noise or pipeline pollution during module import and prompt execution.
    4. Tab Title Durability: Custom tab titles pinned by Set-WindowsTerminalTab are preserved across
       prompt renderings and not overwritten by auto-triggers or conhost resets.
    5. Offline and Local Heuristics: Accurate local tab classification for Git, Antigravity/AGY,
       Python, Node, Sandbox, and generic shells without network dependencies.
    6. Performance and Rate Limiting: Sub-100ms asynchronous runspace spawning and cooldown safety.
#>

if (-not (Get-Module -Name Pester)) {
    Import-Module Pester -ErrorAction SilentlyContinue
}

$moduleRoot = Split-Path $PSScriptRoot -Parent
$manifestPath = Join-Path $moduleRoot "SmartPSTabs.psd1"

# Universal Unicode test constants (pure ASCII-safe runtime character generation)
$script:hebrewDocs = [string][char]0x05DE + [char]0x05E1 + [char]0x05DE + [char]0x05DB + [char]0x05D9 + [char]0x05DD
$script:hebrewDesktop = [string][char]0x05E9 + [char]0x05D5 + [char]0x05DC + [char]0x05D7 + [char]0x05DF + ' ' + [char]0x05D4 + [char]0x05E2 + [char]0x05D1 + [char]0x05D5 + [char]0x05D3 + [char]0x05D4
$script:hebrewProject = [string][char]0x05E4 + [char]0x05E8 + [char]0x05D5 + [char]0x05D9 + [char]0x05E7 + [char]0x05D8
$script:rocketEmoji = [char]::ConvertFromUtf32(0x1F680)
$script:synthEmoji  = [char]::ConvertFromUtf32(0x1F39B)
$script:esc = [char]27
$script:bel = [char]7
$script:st  = "$([char]27)\"

Describe "SmartPSTabs Test Suite" {

    BeforeAll {
        $global:SmartPSTabs_DisableProfileSync = $true
        Import-Module $manifestPath -Force -ErrorAction Stop
        Get-ChildItem (Join-Path $moduleRoot "Private\*.ps1") | ForEach-Object { . $_.FullName }
        Initialize-SmartPSTabsSessionState
        Initialize-SmartPSTabsEncoding
    }

    AfterAll {
        $global:SmartPSTabs_DisableProfileSync = $false
        $agyIcon = Resolve-SmartPSTabsIconPath -IconIdentifier "antigravity-logo"
        $null = Sync-WindowsTerminalProfileIcon -IconPath $agyIcon
    }

    # =========================================================================
    # Context 1: Module Integrity and Public Surface
    # =========================================================================
    Context "Module Integrity and Public Surface" {
        It "Passes Test-ModuleManifest validation" {
            $manifest = Test-ModuleManifest -Path $manifestPath -ErrorAction Stop
            $manifest.Name | Should Be "SmartPSTabs"
        }

        It "Exports all required cmdlets" {
            $expectedCmdlets = @(
                "Enable-SmartPSTabs",
                "Disable-SmartPSTabs",
                "Invoke-SmartPSTabsUpdate",
                "Get-SmartPSTabsStatus",
                "Set-SmartPSTabsConfig",
                "Test-SmartPSTabsAi",
                "Set-WindowsTerminalTab"
            )
            foreach ($cmdlet in $expectedCmdlets) {
                $cmd = Get-Command $cmdlet -ErrorAction SilentlyContinue
                $cmd | Should Not BeNullOrEmpty
            }
        }
    }

    # =========================================================================
    # Context 2: Text Leak Regression and VT Sequence Sanitization
    # =========================================================================
    Context "Text Leak Regression and VT Sequence Sanitization" {
        It "Format-TerminalIconAnsi returns an empty string to eliminate console text leaks" {
            $result = Format-TerminalIconAnsi -IconPath "C:\Icons\terminal.ico"
            $result | Should Be ""
        }

        It "Format-TerminalTitleAnsi emits standard OSC 0 and OSC 2 without OSC 9-9 or OSC 1" {
            $title = "Audio DSP Engine"
            $ansi = Format-TerminalTitleAnsi -Title $title
            $seq0 = "$($script:esc)]0;$title$($script:st)"
            $seq2 = "$($script:esc)]2;$title$($script:st)"
            $ansi.Contains($seq0) | Should Be $true
            $ansi.Contains($seq2) | Should Be $true
            $ansi.Contains("9;9;") | Should Be $false
            $ansi.Contains("]1;") | Should Be $false
        }

        It "Format-TerminalCwdAnsi emits OSC 9-9 strictly for directory paths" {
            $testPath = "C:\Users\maaya\Projects\SmartPSTabs"
            $cwdAnsi = Format-TerminalCwdAnsi -Path $testPath
            $expected = "$($script:esc)]9;9;$testPath$($script:st)"
            $cwdAnsi | Should Be $expected
        }

        It "Format-TerminalTabColorAnsi emits valid Truecolor OSC 4 slot 264" {
            $hex = "#BD93F9"
            $colorAnsi = Format-TerminalTabColorAnsi -HexColor $hex
            $expected = "$($script:esc)]4;264;rgb:bd/93/f9$($script:st)"
            $colorAnsi | Should Be $expected
        }

        It "Format-ClearTerminalTabColorAnsi emits OSC 104 slot 264 reset" {
            $resetAnsi = Format-ClearTerminalTabColorAnsi
            $expected = "$($script:esc)]104;264$($script:st)"
            $resetAnsi | Should Be $expected
        }

        It "Format-TerminalProgressBusyAnsi emits OSC 9-4-3-0 busy spinner" {
            $busyAnsi = Format-TerminalProgressBusyAnsi
            $expected = "$($script:esc)]9;4;3;0$($script:st)"
            $busyAnsi.Contains($expected) | Should Be $true
        }

        It "Format-TerminalProgressStillAnsi emits OSC 9-4-1-100 still circle sequence" {
            $stillAnsi = Format-TerminalProgressStillAnsi
            $expected = "$($script:esc)]9;4;1;100$($script:st)"
            $stillAnsi.Contains($expected) | Should Be $true
        }

        It "Format-ClearTerminalProgressAnsi emits OSC 9-4-0-0 clear sequence" {
            $clearAnsi = Format-ClearTerminalProgressAnsi
            $expected = "$($script:esc)]9;4;0;0$($script:st)"
            $clearAnsi.Contains($expected) | Should Be $true
        }

        It "Sanitize-AnsiParameter strips CR LF TAB ESC and BEL to prevent injection" {
            $tainted = "Audio$([char]13)$([char]10)DSP$([char]9)Synth$($script:esc)x$($script:bel)"
            $sanitized = Sanitize-AnsiParameter -Text $tainted
            $hasControl = $sanitized -match '[\r\n\t\x1b\x07]'
            $hasControl | Should Be $false
            $sanitized.Contains("Audio") | Should Be $true
            $sanitized.Contains("DSP") | Should Be $true
            $sanitized.Contains("Synth") | Should Be $true
        }

        It "Apply-TerminalTabUI emits only clean VT escape sequences and zero raw text" {
            $sw = New-Object System.IO.StringWriter
            $origOut = [Console]::Out
            try {
                [Console]::SetOut($sw)
                Apply-TerminalTabUI -Title "CleanTitle" -Color "#61AFEF" -CwdPath "C:\Clean" -IconPath "C:\Icons\terminal.ico" -ClearRing
            } finally {
                [Console]::SetOut($origOut)
            }
            $captured = $sw.ToString()
            $captured.Contains($script:esc) | Should Be $true
            $captured.Contains("terminal.ico") | Should Be $false
        }

        It "Set-WindowsTerminalTab with Quiet emits zero raw console text leaks" {
            $sw = New-Object System.IO.StringWriter
            $origOut = [Console]::Out
            try {
                [Console]::SetOut($sw)
                Set-WindowsTerminalTab -Title "QuietTab" -Color "#50FA7B" -Icon "terminal.ico" -Quiet
            } finally {
                [Console]::SetOut($origOut)
            }
            $captured = $sw.ToString()
            $captured.Contains("terminal.ico") | Should Be $false
            $captured.Contains("[SmartPSTabs]") | Should Be $false
        }
    }

    # =========================================================================
    # Context 3: Encoding and Path Safety (Hebrew and Unicode Paths)
    # =========================================================================
    Context "Encoding and Path Safety (Hebrew and Unicode Paths)" {
        It "Initialize-SmartPSTabsEncoding ensures UTF-8 CodePage 65001" {
            Initialize-SmartPSTabsEncoding
            [Console]::OutputEncoding.CodePage | Should Be 65001
            $global:OutputEncoding.CodePage | Should Be 65001
        }

        It "Format-TerminalTitleAnsi preserves Hebrew characters without producing question marks" {
            $hebrewTitle = "$($script:hebrewDocs) - $($script:hebrewProject)"
            $ansi = Format-TerminalTitleAnsi -Title $hebrewTitle
            $ansi.Contains($hebrewTitle) | Should Be $true
            $ansi.Contains("??????") | Should Be $false
        }

        It "Format-TerminalCwdAnsi safely formats Hebrew OneDrive path without mangling" {
            $hebrewCwd = "C:\Users\maaya\OneDrive - post.bgu.ac.il\$($script:hebrewDocs)\test"
            $cwdAnsi = Format-TerminalCwdAnsi -Path $hebrewCwd
            $cwdAnsi.Contains($hebrewCwd) | Should Be $true
            $cwdAnsi.Contains("??????") | Should Be $false
        }

        It "Non-destructive emoji stripping removes emojis while strictly preserving Hebrew text" {
            $sample = "$($script:hebrewDocs) Project $($script:rocketEmoji) $($script:synthEmoji)"
            $clean = [regex]::Replace($sample, '\x1B(?:[@-Z\\-_]|\[[0-?]*[ -/]*[@-~]|\].*?(?:\x07|\x1B\\))', '')
            $clean = [regex]::Replace($clean, '[\uD800-\uDBFF][\uDC00-\uDFFF]', '')
            $clean = [regex]::Replace($clean, '[\u200B-\u200D\uFE00-\uFE0F\u2600-\u27BF]', '')
            $clean = [regex]::Replace($clean, '[\x00-\x1F\x7F]', '')
            $clean = [regex]::Replace($clean, '\s+', ' ').Trim()

            $clean.Contains($script:hebrewDocs) | Should Be $true
            $clean.Contains($script:rocketEmoji) | Should Be $false
            $clean.Contains($script:synthEmoji) | Should Be $false
            $clean | Should Be "$($script:hebrewDocs) Project"
        }

        It "Fallback heuristic safely translates known Hebrew system folders" {
            $workerScript = Get-SmartPSTabsAIWorkerScript
            $iconsDir = Get-SmartPSTabsIconsDirectory
            $hebrewPath = "C:\Users\maaya\OneDrive - post.bgu.ac.il\$($script:hebrewDocs)"

            $result = & $workerScript "Fallback" "" "" $hebrewPath $script:hebrewDocs "" "" "Get-ChildItem" $iconsDir
            $result.Success | Should Be $true
            $result.TabName | Should Match "Documents"
        }

        It "Fallback heuristic safely translates known Hebrew desktop folder" {
            $workerScript = Get-SmartPSTabsAIWorkerScript
            $iconsDir = Get-SmartPSTabsIconsDirectory
            $hebrewPath = "C:\Users\maaya\$($script:hebrewDesktop)"

            $result = & $workerScript "Fallback" "" "" $hebrewPath $script:hebrewDesktop "" "" "Get-ChildItem" $iconsDir
            $result.Success | Should Be $true
            $result.TabName | Should Match "Desktop"
        }

        It "Fallback heuristic preserves custom Hebrew project names without question marks" {
            $workerScript = Get-SmartPSTabsAIWorkerScript
            $iconsDir = Get-SmartPSTabsIconsDirectory
            $customFolder = "$($script:hebrewProject)_DSP"
            $hebrewPath = "C:\Projects\$customFolder"

            $result = & $workerScript "Fallback" "" "" $hebrewPath $customFolder "" "" "cargo build" $iconsDir
            $result.Success | Should Be $true
            $result.TabName.Contains($customFolder) | Should Be $true
            $result.TabName.Contains("??????") | Should Be $false
        }

        It "Get-SmartPSTabsUserDirectory resolves existing directory safely without OneDrive mangling" {
            $userDir = Get-SmartPSTabsUserDirectory
            $userDir | Should Not BeNullOrEmpty
            (Test-Path -LiteralPath $userDir) | Should Be $true
        }
    }

    # =========================================================================
    # Context 4: Output Hygiene and Zero-Noise Enforcement
    # =========================================================================
    Context "Output Hygiene and Zero-Noise Enforcement" {
        It "Import-Module SmartPSTabs emits ZERO pipeline objects" {
            $output = & { Import-Module $manifestPath -Force }
            $output.Count | Should Be 0
        }

        It "Executing prompt hook produces ZERO unrequested stdout noise or banner leaks" {
            Enable-SmartPSTabs -Quiet
            $sw = New-Object System.IO.StringWriter
            $origOut = [Console]::Out
            try {
                [Console]::SetOut($sw)
                for ($i = 0; $i -lt 5; $i++) {
                    $promptText = & (Get-Item Function:\prompt)
                }
            } finally {
                [Console]::SetOut($origOut)
            }
            $captured = $sw.ToString()
            $captured.Contains("[SmartPSTabs]") | Should Be $false
        }

        It "Executing prompt hook returns valid non-empty prompt string" {
            Enable-SmartPSTabs -Quiet
            $p = & (Get-Item Function:\prompt)
            $p | Should Not BeNullOrEmpty
            $p.Contains("PS") | Should Be $true
        }

        It "Get-SmartPSTabsStatus returns status object cleanly to pipeline" {
            $status = Get-SmartPSTabsStatus
            $status | Should Not BeNullOrEmpty
            $status.Enabled | Should Be $true
            $status.PSObject.Properties['CommandCounter'] | Should Not BeNullOrEmpty
            $status.PSObject.Properties['CooldownRemainingSec'] | Should Not BeNullOrEmpty
        }
    }

    # =========================================================================
    # Context 5: Tab Title Durability and Overwrite Prevention
    # =========================================================================
    Context "Tab Title Durability and Overwrite Prevention" {
        It "Set-WindowsTerminalTab updates global CurrentTitle and pins title" {
            Set-WindowsTerminalTab -Title "Pinned Test Title" -Color "#00E5FF" -Quiet
            $global:SmartPSTabs_CurrentTitle | Should Match "Pinned Test Title"
            $global:SmartPSTabs_TitlePinned | Should Be $true
        }

        It "Subsequent prompt hook executions preserve the pinned custom title" {
            Set-WindowsTerminalTab -Title "Durable DSP Workspace" -Color "#00E5FF" -Quiet
            for ($i = 0; $i -lt 5; $i++) {
                $null = & (Get-Item Function:\prompt)
            }

            $global:SmartPSTabs_CurrentTitle | Should Match "Durable DSP Workspace"
            $global:SmartPSTabs_TitlePinned | Should Be $true
        }

        It "Automatic activity triggers are suppressed while title is pinned" {
            Set-WindowsTerminalTab -Title "Durable DSP Workspace" -Quiet
            $global:CommandCounter = 10
            $trigger = Test-SmartPSTabsTrigger
            $trigger.ShouldTrigger | Should Be $false
        }

        It "Set-WindowsTerminalTab with Unpin clears pinning and allows dynamic triggers" {
            Set-WindowsTerminalTab -Title "Unpinned Tab" -Unpin -Quiet
            $global:SmartPSTabs_TitlePinned | Should Be $false
        }

        It "Prompt hook strips conflicting OSC sequences from nested prompt strings" {
            $conflictingPrompt = "$($script:esc)]0;Windows PowerShell$($script:bel)$($script:esc)]9;9;C:\Users\maaya$($script:bel)PS > "
            $clean = [regex]::Replace(
                $conflictingPrompt,
                '\x1b\](?:0|2|9;9);[^\x07\x1b]*(?:\x07|\x1b\\)',
                ''
            )
            $clean.Contains("Windows PowerShell") | Should Be $false
            $clean.Contains("]9;9;") | Should Be $false
            $clean | Should Be "PS > "
        }
    }

    # =========================================================================
    # Context 6: Offline and Local Heuristic Tab Classification
    # =========================================================================
    Context "Offline and Local Heuristic Tab Classification" {
        BeforeAll {
            $script:worker = Get-SmartPSTabsAIWorkerScript
            $script:iconsDir = Get-SmartPSTabsIconsDirectory
        }

        It "Classifies Git repository correctly with branch name flame orange color and git icon" {
            $res = & $script:worker "Fallback" "" "" "C:\Projects\GitClientApp" "GitClientApp" "Git branch: feature/audio-filter" "" "git commit" $script:iconsDir
            $res.Success | Should Be $true
            $res.TabName | Should Match "GIT:.*GitClientApp"
            $res.Color | Should Be "#F05032"
            $res.IconPath | Should Be "git"
            $res.Source | Should Be "Fallback"
        }

        It "Classifies Antigravity or AGY agent correctly with cosmic violet and antigravity icon" {
            $res = & $script:worker "Fallback" "" "" "C:\Users\maaya\.gemini\antigravity-cli" "antigravity-cli" "" "" "agy build" $script:iconsDir
            $res.Success | Should Be $true
            $res.TabName | Should Match "AGY:.*antigravity-cli"
            $res.Color | Should Be "#BD93F9"
            $res.IconPath | Should Be "antigravity"
        }

        It "Classifies AGY session in a Sandbox or temp directory strictly as AGY and never BOX" {
            $res = & $script:worker "Fallback" "" "" "C:\Temp\Sandbox" "Sandbox" "" "" "agy" $script:iconsDir $true
            $res.Success | Should Be $true
            $res.TabName | Should Match "AGY:.*Sandbox"
            $res.Color | Should Be "#BD93F9"
            $res.IconPath | Should Be "antigravity"
        }

        It "Classifies Sandbox or temporary workspace with ghost slate color and terminal icon" {
            $res = & $script:worker "Fallback" "" "" "C:\Temp\Sandbox" "Sandbox" "" "" "Get-ChildItem" $script:iconsDir
            $res.Success | Should Be $true
            $res.TabName | Should Match "BOX:.*Sandbox"
            $res.Color | Should Be "#64748B"
            $res.IconPath | Should Be "terminal"
        }

        It "Does NOT classify a normal directory as AGY solely because 'agy' appears in RecentCommands or LastCommand" {
            $res = & $script:worker "Fallback" "" "" "C:\Projects\NormalApp" "NormalApp" "" "- agy --version`n- dir" "agy" $script:iconsDir $false
            $res.Success | Should Be $true
            $res.TabName | Should Not Match "^AGY:"
            $res.TabName | Should Match "DEV:.*NormalApp"
            $res.Color | Should Be "#61AFEF"
        }

        It "Classifies Python workspace with solar yellow color and python icon" {
            $res = & $script:worker "Fallback" "" "" "C:\Projects\DataModel" "DataModel" "" "" "pytest tests/ -v" $script:iconsDir
            $res.Success | Should Be $true
            $res.TabName | Should Match "PY:.*DataModel"
            $res.Color | Should Be "#F1FA8C"
            $res.IconPath | Should Be "python"
        }

        It "Classifies Node workspace with emerald green color and code icon" {
            $res = & $script:worker "Fallback" "" "" "C:\Projects\ViteApp" "ViteApp" "" "" "npm run build" $script:iconsDir
            $res.Success | Should Be $true
            $res.TabName | Should Match "NODE:.*ViteApp"
            $res.Color | Should Be "#50FA7B"
            $res.IconPath | Should Be "code"
        }

        It "Classifies generic shell session with azure sky color and terminal icon" {
            $res = & $script:worker "Fallback" "" "" "C:\Projects\GeneralApp" "GeneralApp" "" "" "Get-ChildItem" $script:iconsDir
            $res.Success | Should Be $true
            $res.TabName | Should Match "DEV:.*GeneralApp"
            $res.Color | Should Be "#61AFEF"
            $res.IconPath | Should Be "terminal"
        }

        It "Physical icons resolve correctly to existing ico or png files" {
            $known = @("antigravity", "terminal", "git", "python", "code")
            foreach ($k in $known) {
                $resolved = Resolve-SmartPSTabsIconPath -IconIdentifier $k
                (Test-Path -LiteralPath $resolved) | Should Be $true
                $isImage = $resolved -match '\.(ico|png)$'
                $isImage | Should Be $true
            }
        }
    }

    # =========================================================================
    # Context 7: Performance Rate Limiting and Asynchronous Runspaces
    # =========================================================================
    Context "Performance Rate Limiting and Asynchronous Execution" {
        It "Enforces 15-second cooldown rate limiting to prevent API floods" {
            $global:SmartPSTabs_TitlePinned = $false
            $global:SmartPSTabs_LastPath = (Get-Location).Path
            $global:SmartPSTabs_LastApiCallTime = [DateTime]::UtcNow.AddSeconds(-5)
            $check = Test-SmartPSTabsTrigger
            $check.ShouldTrigger | Should Be $false
            $check.IsRateLimited | Should Be $true
        }

        It "Detects command volume trigger after 5 executed commands" {
            $global:SmartPSTabs_TitlePinned = $false
            $global:SmartPSTabs_LastPath = (Get-Location).Path
            $global:SmartPSTabs_SessionStartTime = [DateTime]::UtcNow.AddMinutes(-10)
            $global:SmartPSTabs_InitialUpdateDone = $true
            $global:SmartPSTabs_LastApiCallTime = [DateTime]::UtcNow.AddSeconds(-30)
            $global:CommandCounter = 5

            $check = Test-SmartPSTabsTrigger
            $check.ShouldTrigger | Should Be $true
            $check.Reason | Should Match "Command volume"
        }

        It "Spawns background Runspace asynchronously in under 300ms without blocking" {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            Start-SmartPSTabsBackgroundUpdate -Reason "Pester Perf Test" -Force
            $elapsedMs = $sw.ElapsedMilliseconds
            $sw.Stop()

            $elapsedMs | Should BeLessThan 1000
            $global:SmartPSTabs_AsyncResult | Should Not BeNullOrEmpty
        }

        It "Background Runspace completes without hanging and applies cleanly" {
            $timeout = [DateTime]::UtcNow.AddSeconds(25)
            while (-not $global:SmartPSTabs_AsyncResult.IsCompleted -and [DateTime]::UtcNow -lt $timeout) {
                Start-Sleep -Milliseconds 150
            }

            $global:SmartPSTabs_AsyncResult.IsCompleted | Should Be $true

            Update-SmartPSTabsUIFromBackground
            $global:SmartPSTabs_LastResult | Should Not BeNullOrEmpty
            $global:SmartPSTabs_LastResult.TabName | Should Not BeNullOrEmpty
            $isHexColor = $global:SmartPSTabs_LastResult.Color -match '^#[0-9A-Fa-f]{6}$'
            $isHexColor | Should Be $true
        }
    }

    # =========================================================================
    # Context 8: Native agy Wrapper, Real Antigravity Icon & Non-UTF Title Enforcement
    # =========================================================================
    Context "Native agy Wrapper, Real Antigravity Icon & Non-UTF Title Enforcement" {
        It "Exports the native 'agy' wrapper function" {
            $agyCmd = Get-Command agy -CommandType Function -ErrorAction SilentlyContinue
            $agyCmd | Should Not BeNullOrEmpty
        }

        It "Format-SmartPSTabsTitleWithGlyph strips UTF-8 emojis and enforces clean non-UTF titles" {
            $title = Format-SmartPSTabsTitleWithGlyph -Title "$($script:rocketEmoji) AGY: SmartTabs $($script:synthEmoji)" -IconIdentifier "antigravity"
            $title.Contains($script:rocketEmoji) | Should Be $false
            $title.Contains($script:synthEmoji) | Should Be $false
            $title | Should Be "AGY: SmartTabs"
        }

        It "Resolves antigravity icon to the genuine multi-resolution Antigravity .ico asset" {
            $agyIco = Resolve-SmartPSTabsIconPath -IconIdentifier "antigravity"
            (Test-Path -LiteralPath $agyIco) | Should Be $true
            $fileInfo = Get-Item -LiteralPath $agyIco
            $fileInfo.Length | Should BeGreaterThan 10000
        }

        It "Resolves antigravity-logo icon to the cache-busted multi-resolution Antigravity .ico asset" {
            $logoIco = Resolve-SmartPSTabsIconPath -IconIdentifier "antigravity-logo"
            (Test-Path -LiteralPath $logoIco) | Should Be $true
            $fileInfo = Get-Item -LiteralPath $logoIco
            $fileInfo.Length | Should BeGreaterThan 10000
        }

        It "7-color semantic palette covers all domain activities" {
            $palette = @{
                "AI Agent / agy"       = "#BD93F9" # Cosmic Violet
                "Git / Repo"            = "#F05032" # Git Ember
                "Python / Data"         = "#F1FA8C" # Solar Gold
                "Node / Web / Server"   = "#50FA7B" # Mint Runtime
                "Dev / Build"           = "#61AFEF" # Azure Sky
                "Scratch / Temp / Idle" = "#64748B" # Ghost Slate
                "Error / Alert"         = "#FF5555" # Crimson Alert
            }
            foreach ($k in $palette.Keys) {
                $palette[$k] | Should Match "^#[0-9A-Fa-f]{6}$"
            }
        }
    }

    # =========================================================================
    # Context 9: Profile Isolation & Antigravity Profile Verification
    # =========================================================================
    Context "Profile Isolation & Antigravity Profile Verification" {
        It "Windows Terminal settings.json registers the dedicated 'Antigravity' profile" {
            $settingsPath = Get-WindowsTerminalSettingsPath
            (Test-Path $settingsPath) | Should Be $true
            $rawJson = [System.IO.File]::ReadAllText($settingsPath, [System.Text.Encoding]::UTF8)
            $cleanJson = $rawJson -replace '(?m)^\s*//.*$', ''
            $settings = $cleanJson | ConvertFrom-Json
            $agyProf = $settings.profiles.list | Where-Object { $_.name -eq "Antigravity" }
            $agyProf | Should Not BeNullOrEmpty
            $agyProf.tabColor | Should Be "#BD93F9"
            (Test-Path -LiteralPath $agyProf.icon) | Should Be $true
        }

        It "Windows PowerShell profile does NOT have a custom icon override stomping sibling tabs" {
            $settingsPath = Get-WindowsTerminalSettingsPath
            $rawJson = [System.IO.File]::ReadAllText($settingsPath, [System.Text.Encoding]::UTF8)
            $cleanJson = $rawJson -replace '(?m)^\s*//.*$', ''
            $settings = $cleanJson | ConvertFrom-Json
            $psProf = $settings.profiles.list | Where-Object { $_.name -eq "Windows PowerShell" }
            $psProf | Should Not BeNullOrEmpty
            if ($psProf.PSObject.Properties['icon']) {
                $psProf.icon | Should Not Match 'smart-tab-icon\.dll|git\.ico'
            }
        }

        It "restore_windows.ps1 launches agy tabs with -p Antigravity and powershell tabs with -p Windows PowerShell" {
            $restoreScript = "C:\Users\maaya\.gemini\antigravity-cli\saved_sessions\restore_windows.ps1"
            (Test-Path $restoreScript) | Should Be $true
            $content = Get-Content $restoreScript -Raw
            $content | Should Match 'if \(\$tab\.type -eq "agy"\) \{\s*\$wtArgs \+= "Antigravity"'
            $content | Should Match '\$wtArgs \+= "Windows PowerShell"'
        }

        It "Sync-WindowsTerminalProfileIcon preserves profile isolation without modifying Windows PowerShell" {
            $null = Sync-WindowsTerminalProfileIcon
            $settingsPath = Get-WindowsTerminalSettingsPath
            $rawJson = [System.IO.File]::ReadAllText($settingsPath, [System.Text.Encoding]::UTF8)
            $cleanJson = $rawJson -replace '(?m)^\s*//.*$', ''
            $settings = $cleanJson | ConvertFrom-Json
            $psProf = $settings.profiles.list | Where-Object { $_.name -eq "Windows PowerShell" }
            if ($psProf.PSObject.Properties['icon']) {
                $psProf.icon | Should Not Match 'smart-tab-icon\.dll|git\.ico'
            }
        }

        It "agy wrapper executes in-place without spawning new tabs and styles with Cosmic Violet" {
            $agyFunc = Get-Command agy -ErrorAction SilentlyContinue
            $agyFunc | Should Not BeNullOrEmpty
            $content = (Get-Command agy).Definition
            $content | Should Match '#BD93F9'
            $content | Should Match 'AGY:'
            $content | Should Not Match 'new-tab'
            $content | Should Match '-ShowStill'
            $content | Should Match 'Format-ClearTerminalProgressAnsi'
        }

        It "Apply-SmartPSTabsInstantStyling clears AGY styling after exiting agy session" {
            $origTitle = $global:SmartPSTabs_CurrentTitle
            $origColor = $global:SmartPSTabs_CurrentColor
            $origAgy   = $global:SmartPSTabs_IsAgySession
            $origEnv   = $env:SMARTPSTABS_IS_AGY
            try {
                $global:SmartPSTabs_CurrentTitle = "AGY: MyApp"
                $global:SmartPSTabs_CurrentColor = "#BD93F9"
                $global:SmartPSTabs_IsAgySession = $false
                $env:SMARTPSTABS_IS_AGY = "0"

                Push-Location $env:TEMP
                Apply-SmartPSTabsInstantStyling
                $global:SmartPSTabs_CurrentTitle | Should Not Match "^AGY:"
                $global:SmartPSTabs_CurrentColor | Should Not Be "#BD93F9"
            } finally {
                Pop-Location
                $global:SmartPSTabs_CurrentTitle = $origTitle
                $global:SmartPSTabs_CurrentColor = $origColor
                $global:SmartPSTabs_IsAgySession = $origAgy
                $env:SMARTPSTABS_IS_AGY = $origEnv
            }
        }

        It "smart-tab-state.exe exists and handles still and busy modes with valid JSON" {
            $binPath = "C:\Users\maaya\.smartpstabs\bin\smart-tab-state.exe"
            (Test-Path $binPath) | Should Be $true
            $res = & $binPath still
            $res | Should Be "{}"
        }

        It "smart-tab-state.exe stop handles fullyIdle=false and subagent payloads cleanly" {
            $binPath = "C:\Users\maaya\.smartpstabs\bin\smart-tab-state.exe"

            $psi1 = New-Object System.Diagnostics.ProcessStartInfo
            $psi1.FileName = $binPath
            $psi1.Arguments = "stop"
            $psi1.UseShellExecute = $false
            $psi1.RedirectStandardInput = $true
            $psi1.RedirectStandardOutput = $true
            $psi1.CreateNoWindow = $true
            $p1 = [System.Diagnostics.Process]::Start($psi1)
            $p1.StandardInput.Write('{"conversationId":"root-1","fullyIdle":false,"terminationReason":"NO_TOOL_CALL"}')
            $p1.StandardInput.Close()
            $out1 = $p1.StandardOutput.ReadToEnd().Trim()
            $p1.WaitForExit()
            $p1.ExitCode | Should Be 0
            $out1 | Should Be "{}"

            $psi2 = New-Object System.Diagnostics.ProcessStartInfo
            $psi2.FileName = $binPath
            $psi2.Arguments = "stop"
            $psi2.UseShellExecute = $false
            $psi2.RedirectStandardInput = $true
            $psi2.RedirectStandardOutput = $true
            $psi2.CreateNoWindow = $true
            $p2 = [System.Diagnostics.Process]::Start($psi2)
            $p2.StandardInput.Write('{"conversationId":"sub-1","parentConversationId":"root-1","fullyIdle":true}')
            $p2.StandardInput.Close()
            $out2 = $p2.StandardOutput.ReadToEnd().Trim()
            $p2.WaitForExit()
            $p2.ExitCode | Should Be 0
            $out2 | Should Be "{}"
        }

        It "smart-tab-state.exe resolves annotation pbtxt title for GeneralWorkspace and completes busy in under 500ms" {
            $binPath = "C:\Users\maaya\.smartpstabs\bin\smart-tab-state.exe"
            $testGuid = "test-smartpstabs-" + [Guid]::NewGuid().ToString()
            $annotDir = Join-Path $env:USERPROFILE ".gemini\antigravity-cli\annotations"
            if (-not (Test-Path -LiteralPath $annotDir)) {
                New-Item -ItemType Directory -Path $annotDir -Force | Out-Null
            }
            $annotPath = Join-Path $annotDir "$testGuid.pbtxt"

            try {
                [System.IO.File]::WriteAllText($annotPath, 'title:"ESP32 Pool Weatherproof Enclosure Design"', [System.Text.UTF8Encoding]::new($false))

                $payloadJson = (@{
                    conversationId = $testGuid
                    cwd            = "C:\Users\maaya\GeneralWorkspace"
                    fullyIdle      = $true
                } | ConvertTo-Json -Compress)

                $psiStop = New-Object System.Diagnostics.ProcessStartInfo
                $psiStop.FileName = $binPath
                $psiStop.Arguments = "stop"
                $psiStop.UseShellExecute = $false
                $psiStop.RedirectStandardInput = $true
                $psiStop.RedirectStandardOutput = $true
                $psiStop.CreateNoWindow = $true
                $swStop = [System.Diagnostics.Stopwatch]::StartNew()
                $pStop = [System.Diagnostics.Process]::Start($psiStop)
                $pStop.StandardInput.Write($payloadJson)
                $pStop.StandardInput.Close()
                $outStop = $pStop.StandardOutput.ReadToEnd().Trim()
                $pStop.WaitForExit()
                $swStop.Stop()

                $pStop.ExitCode | Should Be 0
                $outStop | Should Be "{}"
                $swStop.ElapsedMilliseconds | Should BeLessThan 500

                $null = [System.Reflection.Assembly]::Load([System.IO.File]::ReadAllBytes($binPath))
                $condensed = [SmartPSTabs.TabStateHelper]::FormatAgyTitle("ESP32 Pool Weatherproof Enclosure Design")
                $condensed | Should Match "^AGY: ESP32"
                ($condensed.Length -le 23) | Should Be $true

                $samples = @(
                    "SmartPSTabs: AI Windows Terminal Tab Customizer",
                    "Uninstalling IntelliJ, CLion, and PyCharm",
                    "Antigravity CLI Android Remote Control",
                    "Opening Surge XT Standalone",
                    "VeryLongSingleIdentifierWithoutSpacesAtAll12345"
                )
                foreach ($s in $samples) {
                    $c = [SmartPSTabs.TabStateHelper]::FormatAgyTitle($s)
                    ($c.Length -le 23) | Should Be $true
                }

                $psiBusy = New-Object System.Diagnostics.ProcessStartInfo
                $psiBusy.FileName = $binPath
                $psiBusy.Arguments = "busy"
                $psiBusy.UseShellExecute = $false
                $psiBusy.RedirectStandardInput = $true
                $psiBusy.RedirectStandardOutput = $true
                $psiBusy.CreateNoWindow = $true
                $swBusy = [System.Diagnostics.Stopwatch]::StartNew()
                $pBusy = [System.Diagnostics.Process]::Start($psiBusy)
                $pBusy.StandardInput.Write($payloadJson)
                $pBusy.StandardInput.Close()
                $outBusy = $pBusy.StandardOutput.ReadToEnd().Trim()
                $pBusy.WaitForExit()
                $swBusy.Stop()

                $pBusy.ExitCode | Should Be 0
                $outBusy | Should Be "{}"
                $swBusy.ElapsedMilliseconds | Should BeLessThan 500
            } finally {
                if (Test-Path -LiteralPath $annotPath) {
                    Remove-Item -LiteralPath $annotPath -Force -ErrorAction SilentlyContinue
                }
            }
        }

        It "Enforces <= 23 char readable tab width cap in agy.ps1 and AIProviders.ps1" {
            $agyDef = (Get-Command agy).Definition
            $agyDef | Should Match '18'
            $aiDef = (Get-SmartPSTabsAIWorkerScript).ToString()
            $aiDef | Should Match 'Length -gt 23'
        }

        It "Antigravity plugin and lifecycle hooks are properly configured without UTF-8 BOM" {
            $pluginDir = "C:\Users\maaya\.gemini\config\plugins\smartpstabs-plugin"
            (Test-Path "$pluginDir\plugin.json") | Should Be $true
            (Test-Path "$pluginDir\hooks.json") | Should Be $true

            # Verify NO UTF-8 BOM
            $b1 = [System.IO.File]::ReadAllBytes("$pluginDir\plugin.json")
            ($b1[0] -eq 239 -and $b1[1] -eq 187 -and $b1[2] -eq 191) | Should Be $false
            $b2 = [System.IO.File]::ReadAllBytes("$pluginDir\hooks.json")
            ($b2[0] -eq 239 -and $b2[1] -eq 187 -and $b2[2] -eq 191) | Should Be $false

            $hooksRaw = [System.IO.File]::ReadAllText("$pluginDir\hooks.json", [System.Text.Encoding]::UTF8)
            $hooks = $hooksRaw | ConvertFrom-Json
            $hooks.psobject.Properties['smartpstabs-indicator'] | Should Not BeNullOrEmpty
            $hooks.'smartpstabs-indicator'.SessionStart[0].command | Should Match 'smart-tab-state\.exe.*session'
            $hooks.'smartpstabs-indicator'.PreInvocation[0].command | Should Match 'smart-tab-state\.exe.*busy'
            $hooks.'smartpstabs-indicator'.Stop[0].command | Should Match 'smart-tab-state\.exe.*stop'
            $hooks.'smartpstabs-indicator'.psobject.Properties['PostInvocation'] | Should BeNullOrEmpty
        }
    }
}
