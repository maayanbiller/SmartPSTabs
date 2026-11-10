<#
.SYNOPSIS
    Asynchronous Runspace execution and UI applicator for SmartPSTabs.
#>

function Apply-SmartPSTabsInstantStyling {
    <#
    .SYNOPSIS
        Applies instant local heuristic styling in < 0.5ms so tabs are never
        left unstyled while waiting for background AI or prompt cycles.
    #>
    Initialize-SmartPSTabsEncoding

    $loc = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
    if (-not $loc) { $loc = (Get-Location).Path }
    $folderName = Split-Path $loc -Leaf
    if (-not $folderName) { $folderName = $loc }

    # Translate common localized Hebrew system folders safely without encoding issues
    $cleanFolder = $folderName
    if ($cleanFolder -match '(?i)(documents|\u05de\u05e1\u05de\u05db\u05d9\u05dd)') {
        $cleanFolder = "Documents"
    } elseif ($cleanFolder -match '(?i)(desktop|\u05e9\u05d5\u05dc\u05d7\u05df)') {
        $cleanFolder = "Desktop"
    } elseif ($cleanFolder -match '(?i)(downloads|\u05d4\u05d5\u05e8\u05d3\u05d5\u05ea)') {
        $cleanFolder = "Downloads"
    } elseif ($cleanFolder -match '(?i)(pictures|\u05ea\u05de\u05d5\u05e0\u05d5\u05ea)') {
        $cleanFolder = "Pictures"
    } elseif ($cleanFolder -match '(?i)(music|\u05de\u05d5\u05d6\u05d9\u05e7\u05d4)') {
        $cleanFolder = "Music"
    } elseif ($cleanFolder -match '(?i)(videos|\u05e1\u05e8\u05d8\u05d5\u05e0\u05d9\u05dd)') {
        $cleanFolder = "Videos"
    }
    if ([string]::IsNullOrWhiteSpace($cleanFolder)) { $cleanFolder = "Workspace" }

    $title = "DEV: $cleanFolder"
    $color = "#61AFEF"
    $icon = "terminal"

    $cmdLine = [System.Environment]::CommandLine
    $isAgent = ($env:SMARTPSTABS_IS_AGY -eq "1") -or
               ($global:SmartPSTabs_IsAgySession -eq $true) -or
               ($global:SmartPSTabs_CurrentTitle -match '^(\p{So}\s*)?AGY:') -or
               ($cmdLine -match '\b(agy|antigravity)\b') -or
               ($loc -match '(?i)[\\/](\.gemini|\.antigravity|antigravity-cli|brain)[\\/]?')

    $gitBranch = ""
    try {
        $gitBranch = git -C $loc branch --show-current 2>$null
    } catch { }

    if ($isAgent) {
        $title = "AGY: $cleanFolder"
        $color = "#BD93F9" # Cosmic Violet
        $icon = "antigravity"
    } elseif ($gitBranch) {
        $title = "GIT: $cleanFolder ($gitBranch)"
        $color = "#F05032" # Flame Orange
        $icon = "git"
    } elseif (Test-Path -LiteralPath (Join-Path $loc "package.json")) {
        $title = "NODE: $cleanFolder"
        $color = "#50FA7B" # Mint Runtime
        $icon = "code"
    } elseif ((Test-Path -LiteralPath (Join-Path $loc "pyproject.toml")) -or (Test-Path -LiteralPath (Join-Path $loc "requirements.txt"))) {
        $title = "PY: $cleanFolder"
        $color = "#F1FA8C" # Solar Gold
        $icon = "python"
    } elseif ($cleanFolder -match '(?i)(temp|scratch|sandbox|box|test)') {
        $title = "BOX: $cleanFolder"
        $color = "#64748B" # Ghost Slate
        $icon = "terminal"
    }

    $resolvedIcon = Resolve-SmartPSTabsIconPath -IconIdentifier $icon
    $global:SmartPSTabs_CurrentTitle = $title
    $global:SmartPSTabs_CurrentColor = $color
    $global:SmartPSTabs_CurrentIcon  = $resolvedIcon

    Apply-TerminalTabUI -Title $title -Color $color -CwdPath $loc -IconPath $resolvedIcon -ClearRing
}

function Start-SmartPSTabsBackgroundUpdate {
    <#
    .SYNOPSIS
        Launches an asynchronous background Runspace to query the Cloud AI API.
        Guarantees ZERO terminal lag and instant non-blocking execution.
    #>
    param(
        [string]$Reason = "Activity trigger",
        [switch]$Force
    )

    Initialize-SmartPSTabsSessionState

    # Watchdog and cleanup for in-flight Runspace
    if ($global:SmartPSTabs_AsyncResult -and -not $global:SmartPSTabs_AsyncResult.IsCompleted) {
        $runningSeconds = ([DateTime]::UtcNow - $global:SmartPSTabs_LastApiCallTime).TotalSeconds
        if ($runningSeconds -gt 25) {
            # Timeout watchdog: dispose hanging runspace and clear busy spinner
            try {
                if ($global:SmartPSTabs_PowerShellInstance) {
                    $global:SmartPSTabs_PowerShellInstance.Stop()
                    $global:SmartPSTabs_PowerShellInstance.Dispose()
                }
            } catch { }
            $global:SmartPSTabs_PowerShellInstance = $null
            $global:SmartPSTabs_AsyncResult = $null
            [Console]::Write((Format-ClearTerminalColorAnsi))
        } else {
            if (-not $Force) { return }
            # If Forced while running, cleanly stop and dispose the existing instance before re-creating
            try {
                if ($global:SmartPSTabs_PowerShellInstance) {
                    $global:SmartPSTabs_PowerShellInstance.Stop()
                    $global:SmartPSTabs_PowerShellInstance.Dispose()
                }
            } catch { }
            $global:SmartPSTabs_PowerShellInstance = $null
            $global:SmartPSTabs_AsyncResult = $null
        }
    }

    # Gather shell context
    $loc = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
    if (-not $loc) { $loc = (Get-Location).Path }
    $folderName = Split-Path $loc -Leaf
    if (-not $folderName) { $folderName = $loc }

    # Check git context
    $gitInfo = ""
    try {
        $gitBranch = git -C $loc branch --show-current 2>$null
        if ($gitBranch) {
            $gitInfo = "Git branch: $gitBranch"
        }
    } catch { }

    # Command history
    $historyItems = Get-History -Count 10 -ErrorAction SilentlyContinue
    $recentCmds = if ($historyItems) {
        ($historyItems | ForEach-Object { "- $($_.CommandLine)" }) -join "`n"
    } else { "" }

    $lastCmd = if ($historyItems) {
        $historyItems[-1].CommandLine
    } else { "" }

    $iconsDir = Get-SmartPSTabsIconsDirectory

    # Load configuration
    $config = Get-SmartPSTabsConfigInternal
    $provider = $config.Provider
    $apiKey = $config.ApiKey
    $model = $config.Model

    # Update state before launch
    $global:SmartPSTabs_LastPath = $loc
    $global:CommandCounter = 0
    $global:SmartPSTabs_LastApiCallTime = [DateTime]::UtcNow
    $global:SmartPSTabs_InitialUpdateDone = $true
    $global:SmartPSTabs_LastTriggerReason = $Reason

    # Detect if active session is an AGY session
    $isAgentSession = ($env:SMARTPSTABS_IS_AGY -eq "1") -or
                      ($global:SmartPSTabs_IsAgySession -eq $true) -or
                      ($global:SmartPSTabs_CurrentTitle -match '^(\p{So}\s*)?AGY:') -or
                      ([System.Environment]::CommandLine -match '\b(agy|antigravity)\b') -or
                      ($loc -match '(?i)[\\/](\.gemini|\.antigravity|antigravity-cli|brain)[\\/]?')

    # Create background PowerShell instance (Runspace)
    try {
        $ps = [System.Management.Automation.PowerShell]::Create()
        $workerScript = Get-SmartPSTabsAIWorkerScript

        $ps.AddScript($workerScript) | Out-Null
        $ps.AddArgument($provider) | Out-Null
        $ps.AddArgument($apiKey) | Out-Null
        $ps.AddArgument($model) | Out-Null
        $ps.AddArgument($loc) | Out-Null
        $ps.AddArgument($folderName) | Out-Null
        $ps.AddArgument($gitInfo) | Out-Null
        $ps.AddArgument($recentCmds) | Out-Null
        $ps.AddArgument($lastCmd) | Out-Null
        $ps.AddArgument($iconsDir) | Out-Null
        $ps.AddArgument([bool]$isAgentSession) | Out-Null

        $global:SmartPSTabs_PowerShellInstance = $ps
        $global:SmartPSTabs_AsyncResult = $ps.BeginInvoke()

        # Tab is already instantly styled with local heuristics; keep it clean and clear any spinner
        Apply-SmartPSTabsInstantStyling

        if ($config.Debug) {
            Write-Verbose "[SmartPSTabs] Background AI task spawned ($Reason)"
        }
    } catch {
        if ($config.Debug) {
            Write-Verbose "[SmartPSTabs] Failed to spawn background runspace: $($_.Exception.Message)"
        }
    }
}

function Update-SmartPSTabsUIFromBackground {
    <#
    .SYNOPSIS
        Checks if the background Runspace has completed and applies the ANSI sequences.
        Called on prompt render with zero overhead.
    #>
    if ($null -eq $global:SmartPSTabs_AsyncResult) {
        return
    }

    if (-not $global:SmartPSTabs_AsyncResult.IsCompleted) {
        # Still running in background, leave untouched
        return
    }

    $ps = $global:SmartPSTabs_PowerShellInstance
    $async = $global:SmartPSTabs_AsyncResult

    # Reset pointers immediately to avoid re-entry
    $global:SmartPSTabs_PowerShellInstance = $null
    $global:SmartPSTabs_AsyncResult = $null

    try {
        $results = $ps.EndInvoke($async)
        if ($results -and $results.Count -gt 0) {
            $data = $results[0]
            if ($data.Success) {
                # AGY Absolute Priority Guard: Every AGY tab MUST always be AGY tag only
                $isAgy = ($env:SMARTPSTABS_IS_AGY -eq "1") -or
                         ($global:SmartPSTabs_IsAgySession -eq $true) -or
                         ($global:SmartPSTabs_CurrentTitle -match '^(\p{So}\s*)?AGY:') -or
                         ([System.Environment]::CommandLine -match '\b(agy|antigravity)\b')
                if ($isAgy) {
                    if ($data.TabName -notmatch '^AGY:') {
                        $stripped = $data.TabName -replace '^[A-Z0-9_-]+:\s*', ''
                        if ([string]::IsNullOrWhiteSpace($stripped)) { $stripped = (Split-Path $loc -Leaf) }
                        $data.TabName = "AGY: $stripped"
                    }
                    $data.Color = "#BD93F9" # Cosmic Violet
                    $data.IconPath = "antigravity"
                }

                # Resolve physical icon path (.ico / .png)
                $resolvedIcon = Resolve-SmartPSTabsIconPath -IconIdentifier $data.IconPath

                # Format final title with crisp glyph
                $finalTitle = Format-SmartPSTabsTitleWithGlyph -Title $data.TabName -IconIdentifier $data.IconPath
                $data.TabName = $finalTitle

                # Store current state globally for prompt hook reassertion
                $global:SmartPSTabs_CurrentTitle = $finalTitle
                $global:SmartPSTabs_CurrentColor = $data.Color
                $global:SmartPSTabs_CurrentIcon  = $resolvedIcon

                $loc = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
                if (-not $loc) { $loc = (Get-Location).Path }

                # Apply Windows Terminal ANSI Escape Sequences (OSC 0/2, OSC 9;9, OSC 4 slot 264)
                # Guarantees progress ring is cleared (OSC 9;4;0;0)
                Apply-TerminalTabUI -Title $finalTitle -Color $data.Color -CwdPath $loc -IconPath $resolvedIcon -ClearRing

                # Record last successful state
                $global:SmartPSTabs_LastResult = @{
                    Timestamp  = [DateTime]::UtcNow
                    TabName    = $data.TabName
                    Color      = $data.Color
                    IconPath   = $resolvedIcon
                    Provider   = $data.Provider
                    Model      = $data.Model
                    Source     = $data.Source
                }

                if ($config.Debug) {
                    Write-Verbose "[SmartPSTabs] Updated tab: '$($data.TabName)' | Color: $($data.Color) | Icon: $(Split-Path $resolvedIcon -Leaf)"
                }
            }
        }
    } catch {
        # Silently catch background errors
    } finally {
        if ($ps) {
            $ps.Dispose()
        }
    }
}
