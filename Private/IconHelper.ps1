<#
.SYNOPSIS
    Icon resolution and Windows Terminal profile sync helper functions.
#>

function Get-SmartPSTabsIconsDirectory {
    $moduleRoot = Split-Path $PSScriptRoot -Parent
    $iconsDir = Join-Path $moduleRoot "icons"
    return $iconsDir
}

function Resolve-SmartPSTabsIconPath {
    <#
    .SYNOPSIS
        Resolves an icon identifier or path to an absolute physical .ico or .png file.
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

    # Clean up identifier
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

    # Fallback to antigravity.ico
    $fallbackIco = Join-Path $iconsDir "antigravity.ico"
    if (Test-Path $fallbackIco) {
        return $fallbackIco
    }

    return $IconIdentifier
}

function Get-WindowsTerminalSettingsPath {
    <#
    .SYNOPSIS
        Locates the Windows Terminal settings.json file.
    #>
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

    return $null
}

function Sync-WindowsTerminalProfileIcon {
    <#
    .SYNOPSIS
        Workaround for Windows Terminal tabs: Updates the active profile's icon property
        in settings.json. Windows Terminal hot-reloads settings.json in real-time,
        instantly applying the non-UTF image icon (.ico/.png) to the tab!
    #>
    param(
        [string]$IconPath,
        [string]$ProfileName = "Windows PowerShell"
    )

    if (-not $IconPath -or -not (Test-Path $IconPath)) {
        return $false
    }

    $settingsPath = Get-WindowsTerminalSettingsPath
    if (-not $settingsPath -or -not (Test-Path $settingsPath)) {
        return $false
    }

    try {
        $rawJson = Get-Content $settingsPath -Raw -Encoding UTF8
        $settings = $rawJson | ConvertFrom-Json

        # Make backup once per session if not already backed up
        $backupPath = "$settingsPath.smartpstabs.bak"
        if (-not (Test-Path $backupPath)) {
            Copy-Item -Path $settingsPath -Destination $backupPath -Force
        }

        # Normalize path for JSON (use forward slashes for clean WT compatibility)
        $normalizedIcon = $IconPath.Replace('\', '/')

        $profileUpdated = $false
        if ($settings.profiles -and $settings.profiles.list) {
            foreach ($prof in $settings.profiles.list) {
                # Target active profile or default profile
                if ($prof.name -eq $ProfileName -or $prof.guid -eq $settings.defaultProfile) {
                    if ($prof.icon -ne $normalizedIcon) {
                        $prof.icon = $normalizedIcon
                        $profileUpdated = $true
                    }
                }
            }
        }

        if ($profileUpdated) {
            # Convert back to JSON and write
            $updatedJson = $settings | ConvertTo-Json -Depth 20
            [System.IO.File]::WriteAllText($settingsPath, $updatedJson, [System.Text.Encoding]::UTF8)
            return $true
        }
    } catch {
        # Silently fail if settings file is locked or invalid JSON
    }

    return $false
}
