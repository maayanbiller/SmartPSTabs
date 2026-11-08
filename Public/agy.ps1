<#
.SYNOPSIS
    Transparent wrapper for agy.exe that dynamically manages Windows Terminal tab styling and profile isolation.

.DESCRIPTION
    Seamless Antigravity Tab Engine:
    - If running in an Antigravity tab ($env:SMARTPSTABS_IS_AGY_TAB -eq '1' or profile 'Antigravity'):
      Instantly applies Cosmic Violet tab styling (#BD93F9), sets title 'AGY: <Folder>',
      and executes agy.exe cleanly in-place with zero console leaks.
    - If running in a standard/default tab (e.g. 'Windows PowerShell'):
      Transparently auto-promotes the session to the dedicated 'Antigravity' profile in the
      current window (-w 0) with the official Antigravity logo (.ico), eliminating manual profile
      selection while preserving 100% profile isolation for sibling tabs.
    - If the current tab is a fresh disposable prompt (history <= 1), the donor tab cleanly closes,
      making the tab morph seamlessly into an Antigravity tab.
    - Supports -Here switch to explicitly force in-place execution in the current tab.
#>
function agy {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$Arguments
    )

    # Detect if explicitly requested to run in-place via -Here or --here
    $runHere = $false
    $filteredArgs = [System.Collections.Generic.List[string]]::new()
    if ($Arguments) {
        foreach ($arg in $Arguments) {
            if ($arg -in @("-Here", "--here", "/here")) {
                $runHere = $true
            } else {
                $filteredArgs.Add($arg)
            }
        }
    }
    $effectiveArgs = $filteredArgs.ToArray()

    $loc = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
    if (-not $loc) { $loc = (Get-Location).Path }
    $folder = Split-Path $loc -Leaf
    if (-not $folder) { $folder = $loc }

    # Check if already running in a dedicated Antigravity tab
    $isAgyTab = ($env:SMARTPSTABS_IS_AGY_TAB -eq '1') -or ($env:WT_PROFILE_NAME -eq 'Antigravity')

    # Check if Windows Terminal is available for seamless handoff
    $wtCmd = Get-Command wt.exe -ErrorAction SilentlyContinue

    # AUTO-PROMOTION: If in a standard tab and wt.exe is available and not forced in-place:
    if (-not $isAgyTab -and -not $runHere -and $wtCmd) {
        $argString = if ($effectiveArgs -and $effectiveArgs.Count -gt 0) {
            ($effectiveArgs | ForEach-Object {
                if ($_ -match '[\s"]') {
                    '`"' + ($_ -replace '"', '\"') + '`"'
                } else {
                    $_
                }
            }) -join " "
        } else { "" }

        $launchCommand = "`$env:SMARTPSTABS_IS_AGY_TAB = '1'; agy $argString"

        $wtArgs = @(
            "-w", "0",
            "new-tab",
            "-p", "Antigravity",
            "-d", $loc,
            "powershell.exe",
            "-NoExit",
            "-Command", $launchCommand
        )

        Start-Process wt.exe -ArgumentList $wtArgs

        # Seamless Morph: If this tab was just opened to run agy (history <= 1), close it
        $history = Get-History -ErrorAction SilentlyContinue
        if (-not $history -or $history.Count -le 1) {
            exit
        } else {
            Write-Host "[SmartPSTabs] Launched Antigravity session with native icon." -ForegroundColor Magenta
            return
        }
    }

    # IN-PLACE EXECUTION HOOK (Runs when already in Antigravity tab or when -Here is passed)
    $agyTitle = "AGY: $folder"
    $agyColor = "#BD93F9" # Cosmic Violet
    $agyIcon  = Resolve-SmartPSTabsIconPath -IconIdentifier "antigravity"

    $global:SmartPSTabs_CurrentTitle = $agyTitle
    $global:SmartPSTabs_CurrentColor = $agyColor
    $global:SmartPSTabs_CurrentIcon  = $agyIcon

    try {
        Apply-TerminalTabUI -Title $agyTitle -Color $agyColor -CwdPath $loc -IconPath $agyIcon -ClearRing
    } catch { }

    # Resolve actual agy.exe binary path
    $realAgy = (Get-Command -CommandType Application agy.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -First 1)
    if (-not $realAgy) {
        $realAgy = (Get-Command agy.exe -ErrorAction SilentlyContinue | Where-Object { $_.CommandType -ne 'Function' } | Select-Object -ExpandProperty Source -First 1)
    }
    if (-not $realAgy) {
        $realAgy = "agy.exe"
    }

    try {
        # Hands console, stdin, stdout, and cursor 100% cleanly to agy
        & $realAgy @effectiveArgs
    } finally {
        # POST-EXECUTION HOOK
        try {
            [Console]::Write((Format-ClearTerminalProgressAnsi))
            Apply-SmartPSTabsInstantStyling
            if (Get-Command Start-SmartPSTabsBackgroundUpdate -ErrorAction SilentlyContinue) {
                Start-SmartPSTabsBackgroundUpdate -Reason "Completed agy session" -Force
            }
        } catch { }
    }
}
