<#
.SYNOPSIS
    Windows Terminal ANSI/VT escape sequence generators and applicators.
.DESCRIPTION
    Compliant with Windows Terminal VT protocols:
    - OSC 0 & OSC 2: Window and tab title management.
    - OSC 9;9: Explicit Current Working Directory (CWD) tracking for tab/pane duplication.
    - OSC 4 (Slot 264) & OSC 104 (Slot 264): Tab background color styling and clean reset.
    - OSC 9;4: Taskbar and tab progress rings (busy, error, warning, clear).
    - Hardened string sanitization to prevent control character injection and buffer text leaks.
#>

function Get-AnsiEscapeChar {
    return [char]27
}

function Get-AnsiBelChar {
    return [char]7
}

function Get-AnsiStringTerminator {
    return "$([char]27)\"
}

function Sanitize-AnsiParameter {
    <#
    .SYNOPSIS
        Strips control characters, newlines, carriage returns, ESC, and BEL
        to guarantee sequences are never prematurely terminated or broken.
    #>
    param([string]$Text)

    if ([string]::IsNullOrEmpty($Text)) {
        return ""
    }
    return ($Text -replace '[\x00-\x1F\x7F]', ' ').Trim()
}

function Convert-HexToRgb {
    param([string]$HexColor)

    $hex = $HexColor -replace '^#', ''
    if ($hex.Length -eq 3) {
        $r = [Convert]::ToInt32($hex.Substring(0,1) * 2, 16)
        $g = [Convert]::ToInt32($hex.Substring(1,1) * 2, 16)
        $b = [Convert]::ToInt32($hex.Substring(2,1) * 2, 16)
        return @{ R = $r; G = $g; B = $b }
    } elseif ($hex.Length -ge 6) {
        $r = [Convert]::ToInt32($hex.Substring(0,2), 16)
        $g = [Convert]::ToInt32($hex.Substring(2,2), 16)
        $b = [Convert]::ToInt32($hex.Substring(4,2), 16)
        return @{ R = $r; G = $g; B = $b }
    }
    return @{ R = 97; G = 175; B = 239 } # Default cyan (#61AFEF)
}

function Format-TerminalTitleAnsi {
    <#
    .SYNOPSIS
        Formats standard XTerm OSC 0 and OSC 2 escape sequences for tab and window titles.
        Supports DirectWrite Unicode glyphs and emojis natively.
    #>
    param([string]$Title)

    $cleanTitle = Sanitize-AnsiParameter -Text $Title
    if ([string]::IsNullOrEmpty($cleanTitle)) {
        return ""
    }

    $esc = Get-AnsiEscapeChar
    $st  = Get-AnsiStringTerminator

    # OSC 0 sets icon name and tab title, OSC 2 sets window title
    $seq0 = "$esc]0;$cleanTitle$st"
    $seq2 = "$esc]2;$cleanTitle$st"

    return "$seq0$seq2"
}

function Format-TerminalCwdAnsi {
    <#
    .SYNOPSIS
        Formats Windows Terminal OSC 9;9 escape sequence for reporting
        the shell's Current Working Directory (CWD).
    #>
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        $Path = $ExecutionContext.SessionState.Path.CurrentLocation.ProviderPath
        if (-not $Path) { $Path = (Get-Location).Path }
    }

    $cleanPath = Sanitize-AnsiParameter -Text $Path
    if ([string]::IsNullOrEmpty($cleanPath)) {
        return ""
    }

    $esc = Get-AnsiEscapeChar
    $st  = Get-AnsiStringTerminator

    return "$esc]9;9;$cleanPath$st"
}

function Format-TerminalTabColorAnsi {
    <#
    .SYNOPSIS
        Sets the Windows Terminal tab background color using extended color slot 264.
        Format: ESC ] 4 ; 264 ; rgb:rr/gg/bb ST
    #>
    param([string]$HexColor)

    if ([string]::IsNullOrWhiteSpace($HexColor)) {
        return ""
    }

    $esc = Get-AnsiEscapeChar
    $st  = Get-AnsiStringTerminator

    $rgb = Convert-HexToRgb -HexColor $HexColor
    $hexR = "{0:x2}" -f $rgb.R
    $hexG = "{0:x2}" -f $rgb.G
    $hexB = "{0:x2}" -f $rgb.B

    return "$esc]4;264;rgb:$hexR/$hexG/$hexB$st"
}

function Format-ClearTerminalTabColorAnsi {
    <#
    .SYNOPSIS
        Resets the Windows Terminal tab background color to default using OSC 104 slot 264.
        Format: ESC ] 104 ; 264 ST
    #>
    $esc = Get-AnsiEscapeChar
    $st  = Get-AnsiStringTerminator
    return "$esc]104;264$st"
}

function Format-TerminalProgressAnsi {
    <#
    .SYNOPSIS
        Controls the Windows Terminal OSC 9;4 progress ring state.
        States:
          0 = Clear / Hidden (default tab appearance)
          1 = Default / Progress active
          2 = Error (Red ring)
          3 = Indeterminate (Animated spinning circle)
          4 = Warning (Yellow / Amber ring)
    #>
    param(
        [ValidateRange(0, 4)]
        [int]$State = 0,

        [ValidateRange(0, 100)]
        [int]$Progress = 0
    )

    $esc = Get-AnsiEscapeChar
    $st  = Get-AnsiStringTerminator
    return "$esc]9;4;$State;$Progress$st"
}

function Format-TerminalProgressBusyAnsi {
    <#
    .SYNOPSIS
        Displays the indeterminate spinning circle on the tab while an AI query or long task runs.
    #>
    return (Format-TerminalProgressAnsi -State 3 -Progress 0)
}

function Format-TerminalProgressStillAnsi {
    <#
    .SYNOPSIS
        Displays the static, closed still circle (determinate 100%) on the tab.
        Hides the PowerShell icon and renders a sleek, non-spinning still circle.
    #>
    return (Format-TerminalProgressAnsi -State 1 -Progress 100)
}

function Format-ClearTerminalProgressAnsi {
    <#
    .SYNOPSIS
        Clears the OSC 9;4 progress ring completely so the tab icon and styling remain uncluttered.
    #>
    return (Format-TerminalProgressAnsi -State 0 -Progress 0)
}

function Format-TerminalIconAnsi {
    <#
    .SYNOPSIS
        Architectural Safeguard:
        Windows Terminal does NOT support setting tab image icons via VT/ANSI escape sequences (Issue #1868).
        Emitting OSC 1 with an icon path causes ConPTY to reject the sequence and leak the path onto the console.
        This function safely returns an empty string, completely preventing text leakage.
    #>
    param([string]$IconPath)

    # Intentionally returns empty string to completely eliminate console buffer leaks.
    return ""
}

function Format-TerminalColorAnsi {
    <#
    .SYNOPSIS
        Backwards-compatible wrapper that sets tab color and clears any progress rings.
    #>
    param(
        [string]$HexColor,
        [switch]$HideProgressRing
    )

    $colorAnsi = Format-TerminalTabColorAnsi -HexColor $HexColor
    $progressAnsi = Format-ClearTerminalProgressAnsi

    return "$colorAnsi$progressAnsi"
}

function Format-ClearTerminalColorAnsi {
    <#
    .SYNOPSIS
        Clears both tab color (OSC 104;264) and progress ring (OSC 9;4;0;0).
    #>
    $clearColor = Format-ClearTerminalTabColorAnsi
    $clearProgress = Format-ClearTerminalProgressAnsi
    return "$clearColor$clearProgress"
}

function Get-Osc94ColorState {
    <#
    .SYNOPSIS
        Retained for backwards compatibility with diagnostic and test suites.
        Maps color mood to OSC 9;4 state (1=Normal, 2=Error, 4=Warning).
    #>
    param([string]$HexColor)

    $rgb = Convert-HexToRgb -HexColor $HexColor
    $r = $rgb.R
    $g = $rgb.G
    $b = $rgb.B

    if ($r -gt 170 -and $g -gt 130 -and $b -lt 150) {
        return 4
    }
    if ($r -gt 160 -and $g -lt 125 -and $b -lt 125) {
        return 2
    }
    return 1
}

function Apply-TerminalTabUI {
    <#
    .SYNOPSIS
        Orchestrates safe application of tab title, working directory, tab color, and progress states.
        Guarantees zero text leaks and 100% protocol fidelity.
    #>
    param(
        [string]$Title,
        [string]$Color,
        [string]$CwdPath,
        [string]$IconPath,
        [switch]$ClearRing,
        [switch]$ClearColor,
        [switch]$ShowBusy,
        [switch]$ShowStill
    )

    if (Get-Command Initialize-SmartPSTabsEncoding -ErrorAction SilentlyContinue) {
        Initialize-SmartPSTabsEncoding
    }

    $combinedAnsi = ""

    # 1. Update Tab & Window Title (OSC 0 & OSC 2)
    if (-not [string]::IsNullOrEmpty($Title)) {
        $combinedAnsi += (Format-TerminalTitleAnsi -Title $Title)

        # Safely set Win32 Console WindowTitle via RawUI (ConPTY automatically translates)
        if ($Host -and $Host.UI -and $Host.UI.RawUI) {
            try {
                $Host.UI.RawUI.WindowTitle = (Sanitize-AnsiParameter -Text $Title)
            } catch { }
        }
    }

    # 2. Update Current Working Directory (OSC 9;9)
    if (-not [string]::IsNullOrEmpty($CwdPath)) {
        $combinedAnsi += (Format-TerminalCwdAnsi -Path $CwdPath)
    }

    # 3. Update Tab Background Color (OSC 4 Slot 264 / OSC 104)
    if ($ClearColor) {
        $combinedAnsi += (Format-ClearTerminalTabColorAnsi)
    } elseif (-not [string]::IsNullOrEmpty($Color)) {
        $combinedAnsi += (Format-TerminalTabColorAnsi -HexColor $Color)
    }

    # 4. Manage Progress States (OSC 9;4)
    if ($ShowBusy) {
        $combinedAnsi += (Format-TerminalProgressBusyAnsi)
    } elseif ($ShowStill) {
        $combinedAnsi += (Format-TerminalProgressStillAnsi)
    } else {
        # Guaranteed cleanup: always emit Clear progress ring (OSC 9;4;0;0)
        # to ensure external tools or interrupted jobs never leave an orphaned spinning circle
        $combinedAnsi += (Format-ClearTerminalProgressAnsi)
    }

    # 5. Flush combined non-printing sequences to console stdout in a single atomic write
    if ($combinedAnsi) {
        [Console]::Write($combinedAnsi)
    }
}
