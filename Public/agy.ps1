<#
.SYNOPSIS
    Transparent wrapper for agy.exe that dynamically manages Windows Terminal tab styling in-place.

.DESCRIPTION
    Pre-execution hook: Synchronously styles the CURRENT tab in-place with:
    - Tab Title: AGY: <Folder> (via OSC 0 and OSC 2)
    - Tab Color: Cosmic Violet #BD93F9 (via OSC 4;264)
    - Clears any prior progress spinners (OSC 9;4;0;0)
    Runs 100% directly in-place in the current console. Hands execution, console handles,
    stdin, stdout, and cursor 100% cleanly to agy.exe with ZERO new tab spawning.
    Post-execution hook: Clears progress rings and restores terminal styling when agy exits.
#>
function agy {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$Arguments
    )

    # 1. PRE-EXECUTION HOOK (Instant in-place styling in < 0.5ms)
    $global:SmartPSTabs_IsAgySession = $true
    $env:SMARTPSTABS_IS_AGY = "1"
    $global:SmartPSTabs_TitlePinned = $true

    $loc = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
    if (-not $loc) { $loc = (Get-Location).Path }
    $folder = Split-Path $loc -Leaf
    if (-not $folder) { $folder = $loc }

    $agyTitle = "AGY: $folder"
    $agyColor = "#BD93F9" # Cosmic Violet
    $agyIcon  = Resolve-SmartPSTabsIconPath -IconIdentifier "antigravity"

    $global:SmartPSTabs_CurrentTitle = $agyTitle
    $global:SmartPSTabs_CurrentColor = $agyColor
    $global:SmartPSTabs_CurrentIcon  = $agyIcon

    try {
        Apply-TerminalTabUI -Title $agyTitle -Color $agyColor -CwdPath $loc -IconPath $agyIcon -ShowStill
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
        # 2. RUN REAL EXECUTABLE 100% IN-PLACE IN THIS EXACT TAB
        # Hands console, stdin, stdout, and cursor 100% cleanly to agy
        & $realAgy @Arguments
    } finally {
        # 3. POST-EXECUTION HOOK
        # Runs the millisecond agy exits, before the next prompt renders
        $global:SmartPSTabs_TitlePinned = $false
        $global:SmartPSTabs_IsAgySession = $false
        $env:SMARTPSTABS_IS_AGY = "0"
        try {
            [Console]::Write((Format-ClearTerminalProgressAnsi))
            Apply-SmartPSTabsInstantStyling
            if (Get-Command Start-SmartPSTabsBackgroundUpdate -ErrorAction SilentlyContinue) {
                Start-SmartPSTabsBackgroundUpdate -Reason "Completed agy session" -Force
            }
        } catch { }
    }
}
