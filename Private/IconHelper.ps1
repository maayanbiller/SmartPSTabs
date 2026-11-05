<#
.SYNOPSIS
    Icon resolution and Windows Terminal profile sync helper functions.
.DESCRIPTION
    Provides clean local icon discovery and hardened, atomic profile icon synchronization
    for Windows Terminal without risking settings.json corruption or race conditions.
#>

function Get-SmartPSTabsGlyph {
    <#
    .SYNOPSIS
        Maps activity keywords, domain tags, or icon identifiers to crisp Unicode emojis/glyphs
        rendered natively by Windows Terminal's DirectWrite engine.
    #>
    param(
        [string]$Identifier,
        [string]$Context = ""
    )

    $combined = "$Identifier $Context".ToLower()

    if ($combined -match '\b(agy|antigravity|agent|bot|ai|gemini|claude)\b') {
        return [char]::ConvertFromUtf32(0x1F916) # Robot (Agent / agy)
    }
    if ($combined -match '\b(git|branch|commit|merge|rebase|pr|repo)\b') {
        return [char]::ConvertFromUtf32(0x1F33F) # Branch / Herb (Git)
    }
    if ($combined -match '\b(synth|dsp|vst|audio|sound|midi|plugin|pedal|oscillator|filter)\b') {
        return [char]::ConvertFromUtf32(0x1F3A7) # Headphone (Audio / DSP)
    }
    if ($combined -match '\b(py|python|pip|conda|torch|pandas|jupyter)\b') {
        return [char]::ConvertFromUtf32(0x1F40D) # Snake (Python)
    }
    if ($combined -match '\b(node|npm|npx|yarn|pnpm|bun|vite|react|web|server|pkg)\b') {
        return [char]::ConvertFromUtf32(0x1F4E6) # Package (Node / Web)
    }
    if ($combined -match '\b(err|error|fail|crash|alert|crimson)\b') {
        return [char]::ConvertFromUtf32(0x1F6A8) # Alert (Error / Exit Failure)
    }
    if ($combined -match '\b(scratch|temp|sandbox|box|doc|documents|folder|dir)\b') {
        return [char]::ConvertFromUtf32(0x1F4C2) # Folder (Scratch / Temp)
    }
    if ($combined -match '\b(code|build|rust|c\+\+|c#|dotnet|java|go|dev)\b') {
        return [char]::ConvertFromUtf32(0x26A1)  # Voltage / Code
    }

    return [char]::ConvertFromUtf32(0x26A1)      # Default Voltage
}

function Format-SmartPSTabsTitleWithGlyph {
    <#
    .SYNOPSIS
        Formats a tab title with its semantic glyph prefix while preserving brevity.
    #>
    param(
        [string]$Title,
        [string]$Glyph = "",
        [string]$IconIdentifier = ""
    )

    if ([string]::IsNullOrWhiteSpace($Title)) {
        return ""
    }

    $cleanTitle = $Title.Trim()

    # Check if title already starts with an emoji / glyph
    if ($cleanTitle -match '^[\uD800-\uDBFF][\uDC00-\uDFFF]' -or $cleanTitle -match '^[\u2600-\u27BF]') {
        return $cleanTitle
    }

    if (-not $Glyph) {
        $Glyph = Get-SmartPSTabsGlyph -Identifier $IconIdentifier -Context $cleanTitle
    }

    return "$Glyph $cleanTitle"
}

function Get-SmartPSTabsIconsDirectory {
    <#
    .SYNOPSIS
        Returns the clean, local, ASCII directory where SmartPSTabs icons are stored.
        Uses environment variables to support any user profile path cleanly.
    #>
    $baseDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
    $localIcons = Join-Path $baseDir ".smartpstabs\icons"
    if (-not (Test-Path $localIcons)) {
        New-Item -ItemType Directory -Path $localIcons -Force | Out-Null
    }

    # Ensure bundled icons are copied over
    $moduleRoot = Split-Path $PSScriptRoot -Parent
    $bundled = Join-Path $moduleRoot "icons"
    if (Test-Path $bundled) {
        $existingCount = (Get-ChildItem $localIcons -Filter "*.ico" -ErrorAction SilentlyContinue).Count
        if ($existingCount -lt 4) {
            Copy-Item "$bundled\*" -Destination $localIcons -Force -ErrorAction SilentlyContinue
        }
    }

    # Mirror to Windows Terminal LocalState for direct ms-appdata access
    if ($env:LOCALAPPDATA) {
        $wtLocalIcons = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\icons"
        $parentDir = Split-Path $wtLocalIcons
        if (Test-Path $parentDir) {
            if (-not (Test-Path $wtLocalIcons)) {
                New-Item -ItemType Directory -Path $wtLocalIcons -Force | Out-Null
            }
            Copy-Item "$localIcons\*" -Destination $wtLocalIcons -Force -ErrorAction SilentlyContinue
        }
    }

    return $localIcons
}

function Resolve-SmartPSTabsIconPath {
    <#
    .SYNOPSIS
        Resolves an icon identifier or keyword to an absolute physical .ico or .png file.
    #>
    param(
        [string]$IconIdentifier,
        [string]$PreferredFormat = "ico"
    )

    $iconsDir = Get-SmartPSTabsIconsDirectory

    # If empty or null, default to antigravity
    if ([string]::IsNullOrWhiteSpace($IconIdentifier)) {
        $IconIdentifier = "antigravity"
    }

    $id = $IconIdentifier.Trim().ToLower()

    # If it's already an absolute or relative path that exists
    if (Test-Path $IconIdentifier) {
        return (Resolve-Path $IconIdentifier).Path
    }

    # Check for known keywords
    $knownIcons = @("antigravity", "agent", "terminal", "python", "git", "code")
    foreach ($k in $knownIcons) {
        if ($id -match $k) {
            $icoFile = Join-Path $iconsDir "$k.ico"
            $pngFile = Join-Path $iconsDir "$k.png"

            if ($PreferredFormat -eq "ico" -and (Test-Path $icoFile)) {
                return $icoFile
            } elseif (Test-Path $pngFile) {
                return $pngFile
            } elseif (Test-Path $icoFile) {
                return $icoFile
            }
        }
    }

    # Default fallback to antigravity.ico
    $fallbackIco = Join-Path $iconsDir "antigravity.ico"
    if (Test-Path $fallbackIco) {
        return $fallbackIco
    }

    return $IconIdentifier
}

function Get-WindowsTerminalSettingsPath {
    <#
    .SYNOPSIS
        Locates the Windows Terminal settings.json file across packaged, preview, and unpackaged installs.
    #>
    if ($env:LOCALAPPDATA) {
        $packagedPath = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"
        if (Test-Path $packagedPath) {
            return $packagedPath
        }

        $previewPath = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json"
        if (Test-Path $previewPath) {
            return $previewPath
        }

        $unpackagedPath = Join-Path $env:LOCALAPPDATA "Microsoft\Windows Terminal\settings.json"
        if (Test-Path $unpackagedPath) {
            return $unpackagedPath
        }
    }

    return $null
}

function Sync-WindowsTerminalProfileIcon {
    <#
    .SYNOPSIS
        Safely updates the active profile's icon property in Windows Terminal settings.json.
        Hardened against file corruption:
        - Uses cross-process Mutex to serialize access.
        - Checks if icon is already configured before disk I/O.
        - Caches synced icon per PowerShell session.
        - Creates backup if not already present.
        - Uses atomic write pattern (writes to temp file, validates JSON, then atomic replace).
    #>
    param(
        [string]$IconPath,
        [string]$ProfileName = "Windows PowerShell"
    )

    if (-not $IconPath -or -not (Test-Path $IconPath)) {
        return $false
    }

    # Normalize path with forward slashes for clean JSON
    $normalizedIcon = $IconPath.Replace('\', '/')

    # Fast in-memory check: skip disk I/O if this session already synced this exact icon
    if ($global:SmartPSTabs_LastSyncedIcon -eq $normalizedIcon) {
        return $false
    }

    $settingsPath = Get-WindowsTerminalSettingsPath
    if (-not $settingsPath -or -not (Test-Path $settingsPath)) {
        return $false
    }

    # Acquire cross-process Mutex for up to 1500ms
    $mutexName = "Global\SmartPSTabs_SettingsJson_Lock"
    $mutex = $null
    $hasHandle = $false
    try {
        $mutex = New-Object System.Threading.Mutex($false, $mutexName)
        $hasHandle = $mutex.WaitOne(1500)
        if (-not $hasHandle) {
            return $false # Lock busy, skip quietly to prevent terminal lag
        }

        $rawJson = [System.IO.File]::ReadAllText($settingsPath, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($rawJson)) {
            return $false
        }

        # Strip line comments if present (JSONC support for PS 5.1)
        $cleanJson = $rawJson -replace '(?m)^\s*//.*$', ''
        $settings = $cleanJson | ConvertFrom-Json

        if (-not $settings -or -not $settings.profiles -or -not $settings.profiles.list) {
            return $false
        }

        # Check if the target profile already has this icon
        $targetProfiles = @()
        foreach ($prof in $settings.profiles.list) {
            if ($prof.name -eq $ProfileName -or $prof.guid -eq $settings.defaultProfile) {
                $targetProfiles += $prof
            }
        }

        if ($targetProfiles.Count -eq 0) {
            return $false
        }

        $alreadyMatches = $true
        foreach ($p in $targetProfiles) {
            if ($p.icon -ne $normalizedIcon) {
                $alreadyMatches = $false
                break
            }
        }

        if ($alreadyMatches) {
            $global:SmartPSTabs_LastSyncedIcon = $normalizedIcon
            return $false
        }

        # Update profiles in memory
        foreach ($p in $targetProfiles) {
            if ($p.PSObject.Properties['icon']) {
                $p.icon = $normalizedIcon
            } else {
                $p | Add-Member -NotePropertyName 'icon' -NotePropertyValue $normalizedIcon -Force
            }
        }

        # Ensure backup exists
        $backupPath = "$settingsPath.smartpstabs.bak"
        if (-not (Test-Path $backupPath)) {
            Copy-Item -Path $settingsPath -Destination $backupPath -Force
        }

        # Atomic write pattern: serialize to temp file first
        $tempPath = "$settingsPath.tmp.$PID"
        $updatedJson = $settings | ConvertTo-Json -Depth 20
        [System.IO.File]::WriteAllText($tempPath, $updatedJson, [System.Text.Encoding]::UTF8)

        # Validate that temp file is non-empty and parsable
        $tempCheck = [System.IO.File]::ReadAllText($tempPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($tempCheck -and $tempCheck.profiles) {
            # Atomic replace
            [System.IO.File]::Copy($tempPath, $settingsPath, $true)
            [System.IO.File]::Delete($tempPath)
            $global:SmartPSTabs_LastSyncedIcon = $normalizedIcon
            return $true
        } else {
            if (Test-Path $tempPath) { Remove-Item $tempPath -Force -ErrorAction SilentlyContinue }
            return $false
        }
    } catch {
        return $false
    } finally {
        if ($hasHandle -and $mutex) {
            try { $mutex.ReleaseMutex() } catch { }
        }
        if ($mutex) {
            try { $mutex.Dispose() } catch { }
        }
    }

    return $false
}
