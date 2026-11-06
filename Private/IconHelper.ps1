<#
.SYNOPSIS
    Icon resolution and Windows Terminal profile sync helper functions.
.DESCRIPTION
    Provides clean local icon discovery and hardened, atomic profile icon synchronization
    for Windows Terminal without risking settings.json corruption or race conditions.
    Uses the official extracted Google Antigravity multi-resolution .ico/.png assets
    and strictly enforces zero UTF-8 emojis in tab titles.
#>

function Strip-SmartPSTabsEmojis {
    <#
    .SYNOPSIS
        Removes any UTF-8 emojis, astral-plane surrogate pairs, dingbats, and variation selectors
        from a title while preserving all standard ASCII and Hebrew/international characters.
    #>
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ""
    }

    $clean = $Text
    # Strip ANSI sequences
    $clean = [regex]::Replace($clean, '\x1B(?:[@-Z\\-_]|\[[0-?]*[ -/]*[@-~]|\].*?(?:\x07|\x1B\\))', '')
    # Strip surrogate pairs (astral plane emojis like 🤖, 🚀, 🌿, 🎧, 🐍)
    $clean = [regex]::Replace($clean, '[\uD800-\uDBFF][\uDC00-\uDFFF]', '')
    # Strip BMP dingbats, variation selectors, zero-width joiners, miscellaneous symbols
    $clean = [regex]::Replace($clean, '[\u200B-\u200D\uFE00-\uFE0F\u2600-\u27BF]', '')
    # Strip control characters
    $clean = [regex]::Replace($clean, '[\x00-\x1F\x7F]', '')
    # Normalize whitespace
    $clean = [regex]::Replace($clean, '\s+', ' ').Trim()

    return $clean
}

function Format-SmartPSTabsTitleWithGlyph {
    <#
    .SYNOPSIS
        Sanitizes a tab title and guarantees zero UTF-8 emojis are present.
        Retained for backwards compatibility with callers.
    #>
    param(
        [string]$Title,
        [string]$Glyph = "",
        [string]$IconIdentifier = ""
    )

    return (Strip-SmartPSTabsEmojis -Text $Title)
}

function Get-SmartPSTabsIconsDirectory {
    <#
    .SYNOPSIS
        Returns the clean, local, ASCII directory where SmartPSTabs icons are stored.
        Uses environment variables to support any user profile path cleanly (never OneDrive).
    #>
    $baseDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
    $localIcons = Join-Path $baseDir ".smartpstabs\icons"
    if (-not (Test-Path $localIcons)) {
        New-Item -ItemType Directory -Path $localIcons -Force | Out-Null
    }

    # Ensure bundled icons (especially the official Antigravity icon) are always up to date
    $moduleRoot = Split-Path $PSScriptRoot -Parent
    $bundled = Join-Path $moduleRoot "icons"
    if (Test-Path $bundled) {
        $bundledAgy = Join-Path $bundled "antigravity.ico"
        $localAgy   = Join-Path $localIcons "antigravity.ico"
        $localLogo  = Join-Path $localIcons "antigravity-logo.ico"
        $needsSync  = (-not (Test-Path $localAgy)) -or (-not (Test-Path $localLogo))
        if (-not $needsSync -and (Test-Path $bundledAgy)) {
            $bInfo = Get-Item $bundledAgy -ErrorAction SilentlyContinue
            $lInfo = Get-Item $localAgy -ErrorAction SilentlyContinue
            if ($bInfo -and $lInfo -and ($bInfo.Length -ne $lInfo.Length)) {
                $needsSync = $true
            }
        }
        if ($needsSync) {
            Copy-Item "$bundled\*" -Destination $localIcons -Force -ErrorAction SilentlyContinue
        }
    }

    # Mirror to Windows Terminal LocalState for direct ms-appdata:///local/icons/ access
    if ($env:LOCALAPPDATA) {
        $wtLocalIcons = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\icons"
        $parentDir = Split-Path $wtLocalIcons
        if (Test-Path $parentDir) {
            if (-not (Test-Path $wtLocalIcons)) {
                New-Item -ItemType Directory -Path $wtLocalIcons -Force -ErrorAction SilentlyContinue | Out-Null
            }
            $wtLogo = Join-Path $wtLocalIcons "antigravity-logo.ico"
            if (-not (Test-Path $wtLogo)) {
                Copy-Item "$localIcons\*" -Destination $wtLocalIcons -Force -ErrorAction SilentlyContinue
            }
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

    # If it's already an existing file path
    if (Test-Path -LiteralPath $IconIdentifier) {
        return (Resolve-Path -LiteralPath $IconIdentifier).Path
    }

    # Map antigravity / agy / agent directly to the official Antigravity icon
    if ($id -match '^(antigravity|antigravity-logo|agy|agent)(\.(ico|png))?$') {
        $logoIco = Join-Path $iconsDir "antigravity-logo.ico"
        $agyIco  = Join-Path $iconsDir "antigravity.ico"
        $agyPng  = Join-Path $iconsDir "antigravity.png"
        if ($PreferredFormat -eq "png" -and (Test-Path $agyPng)) {
            return $agyPng
        }
        if ($id -like "antigravity-logo*" -and (Test-Path $logoIco)) {
            return $logoIco
        }
        if (Test-Path $agyIco) {
            return $agyIco
        }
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
        Safely updates the active profile's icon property in Windows Terminal settings.json
        so Windows Terminal hot-reloads the tab icon immediately via TerminalTab::_UpdateTabIcon.
        Because Windows Terminal shares the 'Windows PowerShell' profile icon across all open
        PowerShell tabs, this function pins the official Antigravity icon ('antigravity-logo.ico')
        to 'Windows PowerShell' and 'Antigravity' profiles unless -AllowOverride is explicitly set,
        preventing background tabs or test suites from wiping out the Antigravity logo.
    #>
    param(
        [string]$IconPath,
        [string]$ProfileName = "Windows PowerShell",
        [switch]$AllowOverride
    )

    if ($global:SmartPSTabs_DisableProfileSync) {
        return $false
    }

    $iconsDir = Get-SmartPSTabsIconsDirectory
    $agyLogoPath = Join-Path $iconsDir "antigravity-logo.ico"
    if (-not (Test-Path $agyLogoPath)) {
        $agyLogoPath = Join-Path $iconsDir "antigravity.ico"
    }

    # Unless -AllowOverride is passed, always ensure the shared profile uses the official Antigravity logo
    # so switching to a generic folder never strips the Antigravity logo from open tabs.
    $effectiveIconPath = if ($AllowOverride -and $IconPath -and (Test-Path $IconPath)) {
        $IconPath
    } else {
        $agyLogoPath
    }

    if (-not $effectiveIconPath -or -not (Test-Path $effectiveIconPath)) {
        return $false
    }

    # Normalize path with forward slashes for clean JSON
    $normalizedIcon = $effectiveIconPath.Replace('\', '/')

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
            return $false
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

        $needsWrite = $false

        # 1. Ensure dedicated 'Antigravity' profile exists with the Antigravity logo
        $agyProfile = $settings.profiles.list | Where-Object { $_.name -eq "Antigravity" } | Select-Object -First 1
        if (-not $agyProfile) {
            $newAgyProfile = [PSCustomObject]@{
                guid        = "{a7b8c9d0-1234-4ef0-9abc-def012345678}"
                name        = "Antigravity"
                commandline = "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
                icon        = $normalizedIcon
                tabColor    = "#BD93F9"
                hidden      = $false
            }
            $settings.profiles.list += $newAgyProfile
            $needsWrite = $true
        } elseif ($agyProfile.icon -ne $normalizedIcon) {
            if ($agyProfile.PSObject.Properties['icon']) {
                $agyProfile.icon = $normalizedIcon
            } else {
                $agyProfile | Add-Member -NotePropertyName 'icon' -NotePropertyValue $normalizedIcon -Force
            }
            $needsWrite = $true
        }

        # 2. Update target profile ('Windows PowerShell' and defaultProfile)
        foreach ($prof in $settings.profiles.list) {
            if ($prof.name -eq $ProfileName -or $prof.guid -eq $settings.defaultProfile) {
                if ($prof.icon -ne $normalizedIcon) {
                    if ($prof.PSObject.Properties['icon']) {
                        $prof.icon = $normalizedIcon
                    } else {
                        $prof | Add-Member -NotePropertyName 'icon' -NotePropertyValue $normalizedIcon -Force
                    }
                    $needsWrite = $true
                }
            }
        }

        if (-not $needsWrite) {
            $global:SmartPSTabs_LastSyncedIcon = $normalizedIcon
            return $false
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
