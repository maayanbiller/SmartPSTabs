<#
.SYNOPSIS
    Transparent wrapper for agy.exe that dynamically manages Windows Terminal tab styling.

.DESCRIPTION
    Pre-execution hook: Synchronously styles tab with 🤖 AGY: <Folder>, Cosmic Violet (#BD93F9),
    and clears any progress ring before agy launches.
    Hands execution, console handles, stdin, stdout, and cursor 100% cleanly to agy.exe.
    Post-execution hook: In the finally block, clears any progress rings and triggers a tab update.
#>
function agy {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$Arguments
    )

    # 1. PRE-EXECUTION HOOK (Instant synchronous styling in < 0.5ms)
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
        Apply-TerminalTabUI -Title $agyTitle -Color $agyColor -CwdPath $loc -IconPath $agyIcon -ClearRing
        $null = Sync-WindowsTerminalProfileIcon -IconPath $agyIcon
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
        # 2. RUN REAL EXECUTABLE
        # Hands console, stdin, stdout, and cursor 100% cleanly to agy
        & $realAgy @Arguments
    } finally {
        # 3. POST-EXECUTION HOOK
        # Runs the millisecond agy exits, before the next prompt renders
        try {
            [Console]::Write((Format-ClearTerminalProgressAnsi))
            Apply-SmartPSTabsInstantStyling
            if (Get-Command Start-SmartPSTabsBackgroundUpdate -ErrorAction SilentlyContinue) {
                Start-SmartPSTabsBackgroundUpdate -Reason "Completed agy session" -Force
            }
        } catch { }
    }
}
