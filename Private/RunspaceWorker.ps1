<#
.SYNOPSIS
    Asynchronous Runspace execution and UI applicator for SmartPSTabs.
#>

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

    # If background update already in progress and not forced
    if ($global:SmartPSTabs_AsyncResult -and -not $global:SmartPSTabs_AsyncResult.IsCompleted) {
        if (-not $Force) { return }
    }

    # Gather shell context
    $loc = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
    if (-not $loc) { $loc = (Get-Location).Path }
    $folderName = Split-Path $loc -Leaf

    # Check git context
    $gitInfo = ""
    try {
        if (Test-Path (Join-Path $loc ".git")) {
            $gitBranch = git -C $loc branch --show-current 2>$null
            if ($gitBranch) {
                $gitInfo = "Git branch: $gitBranch"
            }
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

        $global:SmartPSTabs_PowerShellInstance = $ps
        $global:SmartPSTabs_AsyncResult = $ps.BeginInvoke()

        # Temporarily show busy spinner only while AI API is actively querying
        [Console]::Write((Format-TerminalProgressBusyAnsi))

        if ($config.Debug) {
            Write-Host "[SmartPSTabs] Background AI task spawned ($Reason)" -ForegroundColor DarkGray
        }
    } catch {
        if ($config.Debug) {
            Write-Warning "[SmartPSTabs] Failed to spawn background runspace: $($_.Exception.Message)"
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
                # Resolve physical icon path (.ico / .png)
                $resolvedIcon = Resolve-SmartPSTabsIconPath -IconIdentifier $data.IconPath

                # Apply Windows Terminal ANSI Escape Sequences (OSC 9;9, OSC 9;4, OSC 0/2, OSC 1)
                # Dismisses the loading circle so the custom icon is clean and visible
                Apply-TerminalTabUI -Title $data.TabName -Color $data.Color -IconPath $resolvedIcon -ClearRing

                # Sync Windows Terminal profile icon if configured
                $config = Get-SmartPSTabsConfigInternal
                if ($config.SyncTerminalSettings) {
                    $null = Sync-WindowsTerminalProfileIcon -IconPath $resolvedIcon
                }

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
                    Write-Host "[SmartPSTabs] Updated tab: '$($data.TabName)' | Color: $($data.Color) | Icon: $(Split-Path $resolvedIcon -Leaf)" -ForegroundColor DarkGray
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
