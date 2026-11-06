<#
.SYNOPSIS
    Icon resolution and Windows Terminal per-tab dynamic icon engine.
.DESCRIPTION
    Implements the Windows Terminal per-tab icon workaround discovered from
    Microsoft's Tab.cpp and IconPathConverter.cpp:
    - Configures the shared profile icon in settings.json ONCE to 'smart-tab-icon.dll'
      so IconPathConverter::IconSourceMUX takes the _getImageIconSourceForBinary ->
      SHDefExtractIconW codepath (creating an un-cached per-tab SoftwareBitmapSource).
    - Updates individual tabs out-of-band without reloading settings.json by staging
      the target .ico into 'smart-tab-icon.dll' and pulsing OSC 9;4;1;0 -> 40ms -> OSC 9;4;0;0
      (Tab::HideIcon(true) -> Tab::HideIcon(false)) on ONLY the current tab.
    - Restores 'antigravity.ico' into 'smart-tab-icon.dll' at rest so any active agy.exe
      tab that finishes a turn (emitting OSC 9;4;0;0) always restores the Antigravity logo.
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

    # Ensure bundled icons are copied over and up to date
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

    # Ensure smart-tab-icon.dll exists
    $dllSlot = Join-Path $localIcons "smart-tab-icon.dll"
    if (-not (Test-Path $dllSlot)) {
        $agyIco = Join-Path $localIcons "antigravity.ico"
        if (Test-Path $agyIco) {
            Copy-Item -Path $agyIco -Destination $dllSlot -Force -ErrorAction SilentlyContinue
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
        Ensures the 'Windows PowerShell' profile in settings.json points ONCE to
        'C:/Users/.../.smartpstabs/icons/smart-tab-icon.dll' (enabling SHDefExtractIconW
        per-tab icon loading without settings.json reloads), and then applies the
        requested IconPath to ONLY the current tab via Update-SmartPSTabsPerTabIcon.
    #>
    param(
        [string]$IconPath,
        [string]$ProfileName = "Windows PowerShell"
    )

    if ($global:SmartPSTabs_DisableProfileSync) {
        return $false
    }

    $iconsDir = Get-SmartPSTabsIconsDirectory
    $dllSlotPath = (Join-Path $iconsDir "smart-tab-icon.dll").Replace('\', '/')
    $agyLogoPath = (Join-Path $iconsDir "antigravity-logo.ico").Replace('\', '/')

    $settingsPath = Get-WindowsTerminalSettingsPath
    if ($settingsPath -and (Test-Path $settingsPath)) {
        if ($global:SmartPSTabs_LastSyncedSlot -ne $dllSlotPath) {
            $mutexName = "Global\SmartPSTabs_SettingsJson_Lock"
            $mutex = $null
            $hasHandle = $false
            try {
                $mutex = New-Object System.Threading.Mutex($false, $mutexName)
                $hasHandle = $mutex.WaitOne(1500)
                if ($hasHandle) {
                    $rawJson = [System.IO.File]::ReadAllText($settingsPath, [System.Text.Encoding]::UTF8)
                    if (-not [string]::IsNullOrWhiteSpace($rawJson)) {
                        $cleanJson = $rawJson -replace '(?m)^\s*//.*$', ''
                        $settings = $cleanJson | ConvertFrom-Json
                        if ($settings -and $settings.profiles -and $settings.profiles.list) {
                            $needsWrite = $false

                            # Ensure dedicated Antigravity profile uses antigravity-logo.ico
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
                            } elseif ($agyProfile.icon -ne $agyLogoPath) {
                                $agyProfile.icon = $agyLogoPath
                                $needsWrite = $true
                            }

                            # Ensure Windows PowerShell profile points to smart-tab-icon.dll
                            foreach ($prof in $settings.profiles.list) {
                                if ($prof.name -eq $ProfileName -or $prof.guid -eq $settings.defaultProfile) {
                                    if ($prof.icon -ne $dllSlotPath) {
                                        if ($prof.PSObject.Properties['icon']) {
                                            $prof.icon = $dllSlotPath
                                        } else {
                                            $prof | Add-Member -NotePropertyName 'icon' -NotePropertyValue $dllSlotPath -Force
                                        }
                                        $needsWrite = $true
                                    }
                                }
                            }

                            if ($needsWrite) {
                                # Stage initial icon in smart-tab-icon.dll before saving settings.json
                                if ($IconPath -and (Test-Path $IconPath)) {
                                    Copy-Item -Path $IconPath -Destination (Join-Path $iconsDir "smart-tab-icon.dll") -Force -ErrorAction SilentlyContinue
                                }
                                $tempPath = "$settingsPath.tmp.$PID"
                                $updatedJson = $settings | ConvertTo-Json -Depth 20
                                [System.IO.File]::WriteAllText($tempPath, $updatedJson, [System.Text.Encoding]::UTF8)
                                $tempCheck = [System.IO.File]::ReadAllText($tempPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                                if ($tempCheck -and $tempCheck.profiles) {
                                    [System.IO.File]::Copy($tempPath, $settingsPath, $true)
                                    [System.IO.File]::Delete($tempPath)
                                    Start-Sleep -Milliseconds 120
                                }
                            }
                            $global:SmartPSTabs_LastSyncedSlot = $dllSlotPath
                        }
                    }
                }
            } catch { } finally {
                if ($hasHandle -and $mutex) { try { $mutex.ReleaseMutex() } catch { } }
                if ($mutex) { try { $mutex.Dispose() } catch { } }
            }
        }
    }

    # Now update ONLY the current tab's icon using the DLL + OSC 9;4 pulse
    if ($IconPath -and (Test-Path $IconPath)) {
        return (Update-SmartPSTabsPerTabIcon -IconPath $IconPath)
    }

    return $false
}

function Update-SmartPSTabsPerTabIcon {
    <#
    .SYNOPSIS
        Updates ONLY the calling tab's icon in Windows Terminal without reloading settings.json:
        1. Stages $IconPath into smart-tab-icon.dll
        2. Pulses OSC 9;4;1;0 -> 40ms -> OSC 9;4;0;0 (Tab::HideIcon(true) -> Tab::HideIcon(false))
           so Windows Terminal calls SHDefExtractIconW('smart-tab-icon.dll') on THIS tab only.
        3. Restores antigravity.ico into smart-tab-icon.dll after 25ms so any active agy.exe
           tab that finishes a turn (emitting OSC 9;4;0;0) automatically gets the Antigravity logo.
    #>
    param(
        [string]$IconPath,
        [switch]$ForcePulse
    )

    if ($global:SmartPSTabs_DisableProfileSync) {
        return $false
    }

    if (-not $IconPath -or -not (Test-Path $IconPath)) {
        return $false
    }

    # Skip if Pester StringWriter is capturing Console::Out
    if ([Console]::Out -and [Console]::Out.GetType().Name -eq 'StringWriter') {
        return $false
    }

    # Skip redundant pulse if this tab already applied this exact icon and ForcePulse is not set
    if (-not $ForcePulse -and $global:SmartPSTabs_LastAppliedTabIcon -eq $IconPath) {
        return $false
    }

    $iconsDir = Get-SmartPSTabsIconsDirectory
    $dllSlot  = Join-Path $iconsDir "smart-tab-icon.dll"
    $agyIco   = Join-Path $iconsDir "antigravity.ico"

    # Ensure smart-tab-icon.dll gets a valid .ico binary (if .png was passed, map to matching .ico)
    $icoSource = $IconPath
    if ($icoSource -match '\.png$') {
        $candidateIco = $icoSource -replace '\.png$', '.ico'
        if (Test-Path $candidateIco) { $icoSource = $candidateIco }
    }

    $mutexName = "Global\SmartPSTabs_IconDll_Lock"
    $mutex = $null
    $hasHandle = $false
    try {
        $mutex = New-Object System.Threading.Mutex($false, $mutexName)
        $hasHandle = $mutex.WaitOne(1500)
        if (-not $hasHandle) {
            return $false
        }

        Copy-Item -Path $icoSource -Destination $dllSlot -Force -ErrorAction Stop

        $esc = [char]27
        $st  = "$esc\"
        [Console]::Write("$esc]9;4;1;0$st")
        Start-Sleep -Milliseconds 40
        [Console]::Write("$esc]9;4;0;0$st")
        Start-Sleep -Milliseconds 25

        # Keep antigravity.ico staged at rest so when any agy.exe turn ends and emits OSC 9;4;0;0,
        # that agy tab always extracts the Antigravity icon.
        if (Test-Path $agyIco) {
            Copy-Item -Path $agyIco -Destination $dllSlot -Force -ErrorAction SilentlyContinue
        }

        $global:SmartPSTabs_LastAppliedTabIcon = $IconPath
        return $true
    } catch {
        return $false
    } finally {
        if ($hasHandle -and $mutex) { try { $mutex.ReleaseMutex() } catch { } }
        if ($mutex) { try { $mutex.Dispose() } catch { } }
    }
}
