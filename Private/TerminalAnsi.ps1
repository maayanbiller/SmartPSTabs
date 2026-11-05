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
        State 1: Normal / Accent / Success (Clean / Ready)
        State 2: Error (Red)
        State 4: Warning / Paused (Yellow / Orange)
        Note: State 3 is strictly reserved for in-flight busy spinning.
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

    # 2. Red / Error mood (High Red, Low Green)
    if ($r -gt 160 -and $g -lt 125 -and $b -lt 125) {
        return 2 # Error state (Red ring)
    }

    # 3. Normal / Accent / Violet / Cyan / Blue / Green
    return 1 # Normal state (no infinite spinner!)
}

function Format-TerminalTitleAnsi {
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
    param(
        [string]$HexColor,
        [switch]$HideProgressRing
    )

    $esc = Get-AnsiEscapeChar
    $bel = Get-AnsiBelChar

    # Truecolor OSC 4 slot 264 (Windows Terminal tab background color)
    $rgb = Convert-HexToRgb -HexColor $HexColor
    $hexR = "{0:x2}" -f $rgb.R
    $hexG = "{0:x2}" -f $rgb.G
    $hexB = "{0:x2}" -f $rgb.B
    $seqOsc4 = "$esc]4;264;rgb:$hexR/$hexG/$hexB$bel"

    if ($HideProgressRing) {
        # Clear progress ring so icon is 100% visible and uncluttered
        $seq94 = "$esc]9;4;0;0$bel"
    } else {
        $state = Get-Osc94ColorState -HexColor $HexColor
        $seq94 = "$esc]9;4;$state;100$bel"
    }

    return "$seqOsc4$seq94"
}

function Format-TerminalProgressBusyAnsi {
    <#
    .SYNOPSIS
        Displays the animated indeterminate spinning circle while work is actively in flight.
    #>
    $esc = Get-AnsiEscapeChar
    $bel = Get-AnsiBelChar
    return "$esc]9;4;3;0$bel"
}

function Format-ClearTerminalColorAnsi {
    <#
    .SYNOPSIS
        Clears OSC 9;4 progress ring completely.
    #>
    $esc = Get-AnsiEscapeChar
    $bel = Get-AnsiBelChar
    return "$esc]9;4;0;0$bel"
}

function Format-TerminalIconAnsi {
    param([string]$IconPath)

    $esc = Get-AnsiEscapeChar
    $bel = Get-AnsiBelChar
    return "$esc]1;$IconPath$bel"
}

function Apply-TerminalTabUI {
    param(
        [string]$Title,
        [string]$Color,
        [string]$IconPath,
        [switch]$ClearRing
    )

    $combinedAnsi = ""

    if (-not [string]::IsNullOrEmpty($Title)) {
        $combinedAnsi += (Format-TerminalTitleAnsi -Title $Title)
        try {
            $Host.UI.RawUI.WindowTitle = $Title
        } catch { }
    }

    if (-not [string]::IsNullOrEmpty($Color)) {
        $combinedAnsi += (Format-TerminalColorAnsi -HexColor $Color -HideProgressRing:$ClearRing)
    } elseif ($ClearRing) {
        $combinedAnsi += (Format-ClearTerminalColorAnsi)
    }

    if (-not [string]::IsNullOrEmpty($IconPath)) {
        $combinedAnsi += (Format-TerminalIconAnsi -IconPath $IconPath)
    }

    if ($combinedAnsi) {
        [Console]::Write($combinedAnsi)
    }
}
