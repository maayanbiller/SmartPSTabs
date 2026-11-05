<#
.SYNOPSIS
    Trigger condition detection and rate-limiting safety logic for SmartPSTabs.
#>

function Initialize-SmartPSTabsSessionState {
    <#
    .SYNOPSIS
        Initializes global tracking variables for the session.
    #>
    if (-not $global:SmartPSTabs_SessionStartTime) {
        $global:SmartPSTabs_SessionStartTime = [DateTime]::UtcNow
    }

    if ($null -eq $global:CommandCounter) {
        $global:CommandCounter = 0
    }

    if (-not $global:SmartPSTabs_LastApiCallTime) {
        $global:SmartPSTabs_LastApiCallTime = [DateTime]::MinValue
    }

    if (-not $global:SmartPSTabs_CooldownSeconds) {
        $global:SmartPSTabs_CooldownSeconds = 15
    }

    if (-not $global:SmartPSTabs_LastPath) {
        $loc = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
        if (-not $loc) { $loc = (Get-Location).Path }
        $global:SmartPSTabs_LastPath = $loc
    }

    if ($null -eq $global:SmartPSTabs_LastHistoryId) {
        $last = Get-History -Count 1 -ErrorAction SilentlyContinue
        $global:SmartPSTabs_LastHistoryId = if ($last) { $last.Id } else { 0 }
    }

    if ($null -eq $global:SmartPSTabs_InitialUpdateDone) {
        $global:SmartPSTabs_InitialUpdateDone = $false
    }

    if ($null -eq $global:SmartPSTabs_CurrentTitle) {
        $global:SmartPSTabs_CurrentTitle = ""
    }

    if ($null -eq $global:SmartPSTabs_CurrentColor) {
        $global:SmartPSTabs_CurrentColor = ""
    }

    if ($null -eq $global:SmartPSTabs_CurrentIcon) {
        $global:SmartPSTabs_CurrentIcon = ""
    }

    if ($null -eq $global:SmartPSTabs_TitlePinned) {
        $global:SmartPSTabs_TitlePinned = $false
    }
}

function Test-SmartPSTabsTrigger {
    <#
    .SYNOPSIS
        Evaluates the 4 trigger conditions and enforces rate limiting safety.
        Returns a hashtable with:
            ShouldTrigger: $true / $false
            Reason: String describing the trigger
            IsRateLimited: $true / $false
    #>
    Initialize-SmartPSTabsSessionState

    $now = [DateTime]::UtcNow
    $result = @{
        ShouldTrigger = $false
        Reason        = ""
        IsRateLimited = $false
    }

    # If user pinned the title manually, do not auto-trigger
    if ($global:SmartPSTabs_TitlePinned) {
        return $result
    }

    # Detect if a new command was executed since last check
    $lastHistory = Get-History -Count 1 -ErrorAction SilentlyContinue
    $newCommandExecuted = $false
    $lastCommandLine = ""

    if ($lastHistory -and ($lastHistory.Id -ne $global:SmartPSTabs_LastHistoryId)) {
        $newCommandExecuted = $true
        $lastCommandLine = $lastHistory.CommandLine
        $global:SmartPSTabs_LastHistoryId = $lastHistory.Id
        $global:CommandCounter++
    }

    # 1. Condition 1: The Session is New (first 3 minutes)
    $sessionMinutes = ($now - $global:SmartPSTabs_SessionStartTime).TotalMinutes
    $isSessionNew = ($sessionMinutes -le 3.0)
    $newSessionTrigger = $false
    if ($isSessionNew) {
        if (-not $global:SmartPSTabs_InitialUpdateDone) {
            $newSessionTrigger = $true
        } elseif ($newCommandExecuted) {
            $newSessionTrigger = $true
        }
    }

    # 2. Condition 2: Command Volume (5 new commands executed since last update)
    $commandVolumeTrigger = ($global:CommandCounter -ge 5)

    # 3. Condition 3: Agent Interaction (CLI tools like agy, gemini, claude, copilot, antigravity)
    $agentTrigger = $false

    # A) Check interactive command line from Get-History
    if ($newCommandExecuted -and $lastCommandLine -match '\b(agy|gemini|claude|copilot|antigravity)\b') {
        $agentTrigger = $true
    }

    # B) Check persistent PSReadLine history when a new command was executed
    if (-not $agentTrigger -and $newCommandExecuted) {
        try {
            $histPath = (Get-PSReadLineOption).HistorySavePath
            if ($histPath -and (Test-Path $histPath)) {
                $lastLine = Get-Content $histPath -Tail 1 -ErrorAction SilentlyContinue
                if ($lastLine -match '\b(agy|gemini|claude|copilot|antigravity)\b') {
                    $agentTrigger = $true
                    $lastCommandLine = $lastLine
                }
            }
        } catch { }
    }

    # C) Check session startup commandline (catches tabs spawned with 'agy')
    if (-not $agentTrigger) {
        $cmdLine = [System.Environment]::CommandLine
        if ($cmdLine -match '\b(agy|antigravity)\b') {
            $agentTrigger = $true
            $lastCommandLine = "Session launched with agy"
        }
    }

    # D) Check if agy is running as a child process of THIS specific tab ($PID)
    if (-not $agentTrigger -and $newCommandExecuted) {
        try {
            $childAgy = Get-CimInstance Win32_Process -Filter "ParentProcessId = $PID and Name = 'agy.exe'" -ErrorAction SilentlyContinue
            if ($childAgy) {
                $agentTrigger = $true
                $lastCommandLine = "Active agy child process in this tab"
            }
        } catch { }
    }

    # 4. Condition 4: Path Change ($PWD has changed)
    $currentPath = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
    if (-not $currentPath) { $currentPath = (Get-Location).Path }
    $pathChangeTrigger = ($currentPath -ne $global:SmartPSTabs_LastPath)

    # Check if ANY of the 4 conditions is met
    $conditionMet = $false
    $triggerReason = ""

    if (-not $global:SmartPSTabs_InitialUpdateDone -and $isSessionNew) {
        $conditionMet = $true
        $triggerReason = "New Session startup (first 3 minutes)"
    } elseif ($agentTrigger) {
        $conditionMet = $true
        $triggerReason = "Agent interaction detected: '$lastCommandLine'"
    } elseif ($pathChangeTrigger) {
        $conditionMet = $true
        $triggerReason = "Path changed ($global:SmartPSTabs_LastPath -> $currentPath)"
    } elseif ($commandVolumeTrigger) {
        $conditionMet = $true
        $triggerReason = "Command volume threshold reached ($($global:CommandCounter) commands)"
    } elseif ($newSessionTrigger) {
        $conditionMet = $true
        $triggerReason = "Active command in new session ($([Math]::Round($sessionMinutes, 1))m elapsed)"
    }

    if (-not $conditionMet) {
        return $result
    }

    # Background Runspace Check: Do not overlap if a background call is already in-flight
    if ($global:SmartPSTabs_AsyncResult -and -not $global:SmartPSTabs_AsyncResult.IsCompleted) {
        return $result
    }

    # Rate Limiting Safety Check: Hard cooldown of at least 15 seconds
    $elapsedSeconds = ($now - $global:SmartPSTabs_LastApiCallTime).TotalSeconds
    if ($elapsedSeconds -lt $global:SmartPSTabs_CooldownSeconds) {
        $result.IsRateLimited = $true
        return $result
    }

    # All criteria satisfied!
    $result.ShouldTrigger = $true
    $result.Reason = $triggerReason

    return $result
}
