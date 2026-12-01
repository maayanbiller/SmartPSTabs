<#
.SYNOPSIS
    Icon resolution and Windows Terminal profile sync helper functions.
.DESCRIPTION
    Provides clean local icon discovery and hardened profile configuration for Windows Terminal:
    - Registers the dedicated 'Antigravity' profile in settings.json with the official Antigravity logo
      (C:/Users/maaya/.smartpstabs/icons/antigravity.ico) and Cosmic Violet tabColor (#BD93F9).
    - Preserves 'Windows PowerShell' profile defaults so regular tabs (DEV, Git, Python, Home)
      retain their standard terminal appearance without cross-tab icon stomping.
    - Strictly enforces zero UTF-8 emojis in tab titles.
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
    #>
    $baseDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
    $localIcons = Join-Path $baseDir ".smartpstabs\icons"
    if (-not (Test-Path $localIcons)) {
        New-Item -ItemType Directory -Path $localIcons -Force | Out-Null
    }

    # Ensure bundled icons (especially the official Antigravity icon) are up to date
    $moduleRoot = Split-Path $PSScriptRoot -Parent
    $bundled = Join-Path $moduleRoot "icons"
    if (Test-Path $bundled) {
        $bundledAgy = Join-Path $bundled "antigravity.ico"
        $localAgy   = Join-Path $localIcons "antigravity.ico"
        $needsSync  = (-not (Test-Path $localAgy))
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

    if ([string]::IsNullOrWhiteSpace($IconIdentifier)) {
        $IconIdentifier = "terminal"
    }

    $id = $IconIdentifier.Trim().ToLower()

    if (Test-Path -LiteralPath $IconIdentifier) {
        return (Resolve-Path -LiteralPath $IconIdentifier).Path
    }

    if ($id -match '^(antigravity|antigravity-logo|agy|agent)(\.(ico|png))?$') {
        $agyIco = Join-Path $iconsDir "antigravity.ico"
        $agyPng = Join-Path $iconsDir "antigravity.png"
        if ($PreferredFormat -eq "png" -and (Test-Path $agyPng)) {
            return $agyPng
        }
        if (Test-Path $agyIco) {
            return $agyIco
        }
    }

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

    $fallbackIco = Join-Path $iconsDir "terminal.ico"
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
        Configures Windows Terminal settings.json once to ensure the dedicated 'Antigravity'
        profile is registered with the official Antigravity logo and Cosmic Violet tab color,
        and ensures 'Windows PowerShell' profile does not have an icon override that would
        clobber sibling tabs.
    #>
    param(
        [string]$IconPath = "",
        [string]$ProfileName = "Antigravity"
    )

    if ($global:SmartPSTabs_DisableProfileSync) {
        return $false
    }

    $iconsDir = Get-SmartPSTabsIconsDirectory
    $agyLogoPath = (Join-Path $iconsDir "antigravity.ico").Replace('\', '/')

    $settingsPath = Get-WindowsTerminalSettingsPath
    if (-not $settingsPath -or -not (Test-Path $settingsPath)) {
        return $false
    }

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

        $cleanJson = $rawJson -replace '(?m)^\s*//.*$', ''
        $settings = $cleanJson | ConvertFrom-Json
        if (-not $settings -or -not $settings.profiles -or -not $settings.profiles.list) {
            return $false
        }

        $needsWrite = $false

        # 1. Clean 'Windows PowerShell' profile: remove any icon property
        foreach ($prof in $settings.profiles.list) {
            if ($prof.name -eq "Windows PowerShell") {
                if ($prof.PSObject.Properties['icon']) {
                    $prof.PSObject.Properties.Remove('icon')
                    $needsWrite = $true
                }
            }
        }

        # 2. Ensure dedicated 'Antigravity' profile exists with official icon
        $agyProfile = $settings.profiles.list | Where-Object { $_.name -eq "Antigravity" } | Select-Object -First 1
        if (-not $agyProfile) {
            $newAgyProfile = [PSCustomObject]@{
                guid        = "{a7b8c9d0-1234-4ef0-9abc-def012345678}"
                name        = "Antigravity"
                commandline = "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
                icon        = $agyLogoPath
                tabColor    = "#BD93F9"
                hidden      = $false
            }
            $settings.profiles.list += $newAgyProfile
            $needsWrite = $true
        } else {
            if ($agyProfile.icon -ne $agyLogoPath) {
                $agyProfile.icon = $agyLogoPath
                $needsWrite = $true
            }
            if ($agyProfile.tabColor -ne "#BD93F9") {
                $agyProfile.tabColor = "#BD93F9"
                $needsWrite = $true
            }
            if ($agyProfile.PSObject.Properties['environment'] -and $agyProfile.environment.PSObject.Properties['SMARTPSTABS_IS_AGY']) {
                $agyProfile.environment.PSObject.Properties.Remove('SMARTPSTABS_IS_AGY')
                if (-not $agyProfile.environment.PSObject.Properties.Count) {
                    $agyProfile.PSObject.Properties.Remove('environment')
                }
                $needsWrite = $true
            }
        }

        if (-not $needsWrite) {
            return $false
        }

        $backupPath = "$settingsPath.smartpstabs.bak"
        if (-not (Test-Path $backupPath)) {
            Copy-Item -Path $settingsPath -Destination $backupPath -Force
        }

        $tempPath = "$settingsPath.tmp.$PID"
        $updatedJson = $settings | ConvertTo-Json -Depth 20
        [System.IO.File]::WriteAllText($tempPath, $updatedJson, [System.Text.Encoding]::UTF8)
        $tempCheck = [System.IO.File]::ReadAllText($tempPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($tempCheck -and $tempCheck.profiles) {
            [System.IO.File]::Copy($tempPath, $settingsPath, $true)
            [System.IO.File]::Delete($tempPath)
            return $true
        } else {
            if (Test-Path $tempPath) { Remove-Item $tempPath -Force -ErrorAction SilentlyContinue }
            return $false
        }
    } catch {
        return $false
    } finally {
        if ($hasHandle -and $mutex) { try { $mutex.ReleaseMutex() } catch { } }
        if ($mutex) { try { $mutex.Dispose() } catch { } }
    }

    return $false
}
