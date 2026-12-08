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

    $loc = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
    if (-not $loc) { $loc = (Get-Location).Path }
    $folder = Split-Path $loc -Leaf
    if (-not $folder) { $folder = $loc }

    $condenseBody = {
        param([string]$Text)
        $clean = ($Text -replace '[\x00-\x1F\x7F]', ' ' -replace '\s+', ' ').Trim()
        $clean = $clean -replace '^(?i)(?:AGY\s*CLI:\s*|AGY:\s*|Antigravity\s+CLI\s*:?\s*|Antigravity\s*:?\s*)', ''
        $clean = $clean.Trim()
        if ($clean.Length -gt 18) {
            $colonIdx = $clean.IndexOf(':')
            if ($colonIdx -gt 0) {
                $left = $clean.Substring(0, $colonIdx).Trim()
                if ($left.Length -ge 3 -and $left.Length -le 18) { $clean = $left }
            }
        }
        if ($clean.Length -gt 18) {
            $noVerb = ($clean -replace '^(?i)(?:Setting\s+up|Uninstalling|Implementing|Configuring|Installing|Implement|Configure|Creating|Building|Opening|Fixing|Create|Build|Fix)\b\s*', '').Trim()
            if ($noVerb.Length -ge 3) { $clean = $noVerb }
        }
        if ($clean.Length -gt 18) {
            $clean = ($clean.Replace(',', ' ') -replace '\s+', ' ').Trim()
        }
        if ($clean.Length -gt 18) {
            $cut = $clean.LastIndexOf(' ', 18)
            $clean = if ($cut -gt 0) { $clean.Substring(0, $cut).Trim() } else { $clean.Substring(0, 18).Trim() }
            $clean = $clean.TrimEnd(':', ',', '-', '&', '.', '/', ' ')
        }
        if ([string]::IsNullOrWhiteSpace($clean)) { return "Workspace" }
        return $clean
    }

    $agyTitle = "AGY: $(& $condenseBody $folder)"

    # Resolve conversation title from annotations\<id>.pbtxt immediately when resuming (--conversation / -c)
    if ($Arguments -and $Arguments.Count -gt 0) {
        $resumeId = ""
        for ($i = 0; $i -lt $Arguments.Count; $i++) {
            $arg = [string]$Arguments[$i]
            if (($arg -eq "--conversation" -or $arg -eq "-c") -and ($i + 1 -lt $Arguments.Count)) {
                $resumeId = [string]$Arguments[$i + 1]
                break
            } elseif ($arg -match '^(?:--conversation|-c)=(.+)$') {
                $resumeId = $matches[1]
                break
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($resumeId)) {
            $safeId = Split-Path ($resumeId.Trim()) -Leaf
            $annotFile = Join-Path $env:USERPROFILE ".gemini\antigravity-cli\annotations\$safeId.pbtxt"
            if (Test-Path -LiteralPath $annotFile) {
                try {
                    $annotRaw = [System.IO.File]::ReadAllText($annotFile, [System.Text.Encoding]::UTF8)
                    $m = [regex]::Match($annotRaw, 'title\s*:\s*"((?:\\.|[^"\\])*)"')
                    if ($m.Success) {
                        $rawTitle = [regex]::Unescape($m.Groups[1].Value)
                        $condensed = & $condenseBody $rawTitle
                        if (-not [string]::IsNullOrWhiteSpace($condensed)) {
                            $agyTitle = "AGY: $condensed"
                        }
                    }
                } catch { }
            }
        }
    }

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
        $global:SmartPSTabs_IsAgySession = $false
        $env:SMARTPSTABS_IS_AGY = "0"
        $global:SmartPSTabs_CurrentTitle = ""
        $global:SmartPSTabs_CurrentColor = ""
        try {
            [Console]::Write((Format-ClearTerminalProgressAnsi))
            Apply-SmartPSTabsInstantStyling
            if (Get-Command Start-SmartPSTabsBackgroundUpdate -ErrorAction SilentlyContinue) {
                Start-SmartPSTabsBackgroundUpdate -Reason "Completed agy session" -Force
            }
        } catch { }
    }
}
