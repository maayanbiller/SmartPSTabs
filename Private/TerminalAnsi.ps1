<#
.SYNOPSIS
    Windows Terminal ANSI escape sequence generators and applicators.
#>

function Get-AnsiEscapeChar {
    return [char]27
}

function Get-AnsiBelChar {
    return [char]7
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

function Get-Osc94ColorState {
    <#
    .SYNOPSIS
        Maps an RGB/Hex color to a Windows Terminal OSC 9;4 progress ring color state:
        State 1: Normal / Success (Green/Theme Accent)
        State 2: Error (Red)
        State 3: Indeterminate / Pulsing (Purple / Violet / Cyan)
        State 4: Warning / Paused (Yellow / Orange)
    #>
    param([string]$HexColor)

    $rgb = Convert-HexToRgb -HexColor $HexColor
    $r = $rgb.R
    $g = $rgb.G
    $b = $rgb.B

    # 1. Yellow / Amber / Warning mood (High Red & High Green)
    if ($r -gt 170 -and $g -gt 130 -and $b -lt 150) {
        return 4 # Warning state (Yellow/Orange ring)
    }

    # 2. Purple / Violet / Cyan / Agent mood (e.g. #BD93F9, #7C4DFF, #00E5FF)
    if (($r -gt 120 -and $b -gt 160) -or ($g -gt 160 -and $b -gt 180)) {
        return 3 # Indeterminate state (Pulsing violet/cyan spinner ring)
    }

    # 3. Red / Error mood (High Red, Low Green)
    if ($r -gt 160 -and $g -lt 125 -and $b -lt 125) {
        return 2 # Error state (Red ring)
    }

    # 4. Normal / Success / Blue / Green mood
    return 1 # Normal state
}

function Format-TerminalTitleAnsi {
    <#
    .SYNOPSIS
        Formats OSC 9;9 (Windows Terminal CWD/Title) as well as OSC 0 and OSC 2.
    #>
    param([string]$Title)

    $esc = Get-AnsiEscapeChar
    $bel = Get-AnsiBelChar

    # OSC 9;9 (ConEmu / Windows Terminal standard path & title tracker)
    $seq99 = "$esc]9;9;$Title$bel"

    # OSC 0 (Standard xterm tab & window title)
    $seq0 = "$esc]0;$Title$bel"

    # OSC 2 (Standard window title)
    $seq2 = "$esc]2;$Title$bel"

    return "$seq99$seq0$seq2"
}

function Format-TerminalColorAnsi {
    <#
    .SYNOPSIS
        Formats OSC 9;4 color sequence and Truecolor OSC 4 slot 264.
    #>
    param([string]$HexColor)

    $esc = Get-AnsiEscapeChar
    $bel = Get-AnsiBelChar

    $state = Get-Osc94ColorState -HexColor $HexColor

    # OSC 9;4 for colors (ConEmu / Windows Terminal progress ring color)
    $seq94 = "$esc]9;4;$state;100$bel"

    # Truecolor OSC 4 slot 264 (Windows Terminal tab background color)
    $rgb = Convert-HexToRgb -HexColor $HexColor
    $hexR = "{0:x2}" -f $rgb.R
    $hexG = "{0:x2}" -f $rgb.G
    $hexB = "{0:x2}" -f $rgb.B
    $seqOsc4 = "$esc]4;264;rgb:$hexR/$hexG/$hexB$bel"

    return "$seq94$seqOsc4"
}

function Format-TerminalIconAnsi {
    <#
    .SYNOPSIS
        Formats OSC 1 (Change Icon) sequence with the non-UTF icon file path or identifier.
    #>
    param([string]$IconPath)

    $esc = Get-AnsiEscapeChar
    $bel = Get-AnsiBelChar

    # OSC 1 (Xterm / ConEmu icon identifier escape sequence)
    return "$esc]1;$IconPath$bel"
}

function Format-ClearTerminalColorAnsi {
    <#
    .SYNOPSIS
        Clears OSC 9;4 and resets tab color.
    #>
    $esc = Get-AnsiEscapeChar
    $bel = Get-AnsiBelChar
    return "$esc]9;4;0;0$bel"
}

function Apply-TerminalTabUI {
    <#
    .SYNOPSIS
        Emits the ANSI escape sequences directly to the terminal stdout stream
        and updates the window title.
    #>
    param(
        [string]$Title,
        [string]$Color,
        [string]$IconPath
    )

    $combinedAnsi = ""

    if (-not [string]::IsNullOrEmpty($Title)) {
        $combinedAnsi += (Format-TerminalTitleAnsi -Title $Title)
        try {
            $Host.UI.RawUI.WindowTitle = $Title
        } catch { }
    }

    if (-not [string]::IsNullOrEmpty($Color)) {
        $combinedAnsi += (Format-TerminalColorAnsi -HexColor $Color)
    }

    if (-not [string]::IsNullOrEmpty($IconPath)) {
        $combinedAnsi += (Format-TerminalIconAnsi -IconPath $IconPath)
    }

    if ($combinedAnsi) {
        [Console]::Write($combinedAnsi)
    }
}
