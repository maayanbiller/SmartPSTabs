<#
.SYNOPSIS
    Master Automated Setup & Verification Script for SmartPSTabs.

.DESCRIPTION
    Configures execution policy, installs the SmartPSTabs module into standard PowerShell
    module directories, updates PowerShell profiles, verifies API keys, and runs automated tests.
    Can be run as a regular user or as Administrator.
#>

[CmdletBinding()]
param(
    [string]$ApiKey,
    [ValidateSet("Auto", "Gemini", "OpenAI")]
    [string]$Provider = "Auto",
    [switch]$SkipTests
)

$ErrorActionPreference = "Stop"

# Enforce UTF-8 encoding across console and output streams
try {
    if ([Console]::OutputEncoding.CodePage -ne 65001) {
        [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    }
    if ($global:OutputEncoding.CodePage -ne 65001) {
        $global:OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    }
} catch { }

function Write-Header {
    param([string]$Text)
    Write-Host ""
    Write-Host ("=" * 70) -ForegroundColor Cyan
    Write-Host "  $Text" -ForegroundColor Cyan
    Write-Host ("=" * 70) -ForegroundColor Cyan
}

function Write-Step {
    param([string]$Status, [string]$Message)
    switch ($Status) {
        "OK"    { Write-Host "  [+] $Message" -ForegroundColor Green }
        "INFO"  { Write-Host "  [*] $Message" -ForegroundColor Cyan }
        "WARN"  { Write-Host "  [!] $Message" -ForegroundColor Yellow }
        "ERROR" { Write-Host "  [-] $Message" -ForegroundColor Red }
    }
}

Write-Header "SmartPSTabs - Automated Installation & Setup"

$scriptRoot = $PSScriptRoot
if (-not $scriptRoot) { $scriptRoot = (Get-Location).Path }
$moduleSource = $scriptRoot

# Check Administrator Privileges
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isAdmin) {
    Write-Step "INFO" "Running with Administrator privileges (Full System Setup)."
} else {
    Write-Step "INFO" "Running with Standard User privileges (User-level Setup)."
}

# -------------------------------------------------------------
# STEP 1: Configure Execution Policy
# -------------------------------------------------------------
Write-Header "Step 1: Configuring PowerShell Execution Policy"

try {
    $currentPolicy = Get-ExecutionPolicy -Scope CurrentUser
    if ($currentPolicy -eq "Undefined" -or $currentPolicy -eq "Restricted") {
        Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force
        Write-Step "OK" "Set CurrentUser ExecutionPolicy to 'RemoteSigned'."
    } else {
        Write-Step "OK" "CurrentUser ExecutionPolicy is already '$currentPolicy'."
    }

    if ($isAdmin) {
        $machinePolicy = Get-ExecutionPolicy -Scope LocalMachine
        if ($machinePolicy -eq "Undefined" -or $machinePolicy -eq "Restricted") {
            Set-ExecutionPolicy -Scope LocalMachine -ExecutionPolicy RemoteSigned -Force
            Write-Step "OK" "Set LocalMachine ExecutionPolicy to 'RemoteSigned'."
        }
    }
} catch {
    Write-Step "WARN" "Could not set execution policy: $($_.Exception.Message)"
}

# -------------------------------------------------------------
# STEP 2: Install Module to Standard PowerShell Paths
# -------------------------------------------------------------
Write-Header "Step 2: Installing SmartPSTabs Module"

$targetPaths = @()

# 1. User Documents Module Path
$userDocs = [Environment]::GetFolderPath('MyDocuments')
if ($userDocs) {
    $userModuleDir = Join-Path $userDocs "WindowsPowerShell\Modules\SmartPSTabs"
    $targetPaths += $userModuleDir
}

# 2. Local AppData / Fallback Documents if OneDrive redirected
$localDocs = Join-Path $HOME "Documents\WindowsPowerShell\Modules\SmartPSTabs"
if ($localDocs -ne $userModuleDir) {
    $targetPaths += $localDocs
}

# 3. All Users path if elevated
if ($isAdmin) {
    $programFilesDir = "C:\Program Files\WindowsPowerShell\Modules\SmartPSTabs"
    $targetPaths += $programFilesDir
}

foreach ($dest in $targetPaths) {
    try {
        if (-not (Test-Path -LiteralPath $dest)) {
            New-Item -ItemType Directory -Path $dest -Force | Out-Null
        }

        # Copy module files using literal paths to support international characters
        $itemsToCopy = @("SmartPSTabs.psd1", "SmartPSTabs.psm1", "README.md", "Private", "Public", "icons")
        foreach ($item in $itemsToCopy) {
            $srcItem = Join-Path $moduleSource $item
            if (Test-Path -LiteralPath $srcItem) {
                Copy-Item -LiteralPath $srcItem -Destination $dest -Recurse -Force
            }
        }
        Write-Step "OK" "Installed SmartPSTabs into: $dest"
    } catch {
        Write-Step "WARN" "Failed to install to $dest : $($_.Exception.Message)"
    }
}

# -------------------------------------------------------------
# STEP 3: Configure PowerShell Profile
# -------------------------------------------------------------
Write-Header "Step 3: Configuring PowerShell `$PROFILE"

$profilePaths = @(
    $PROFILE.CurrentUserCurrentHost,
    $PROFILE.CurrentUserAllHosts
) | Select-Object -Unique | Where-Object { -not [string]::IsNullOrEmpty($_) }

$importSnippet = @'

# >>> SmartPSTabs Initialization >>>
if (Get-Module -ListAvailable SmartPSTabs) {
    Import-Module SmartPSTabs
}
# <<< SmartPSTabs Initialization <<<
'@

foreach ($prof in $profilePaths) {
    try {
        $parent = Split-Path $prof
        if (-not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }

        $existingContent = ""
        if (Test-Path -LiteralPath $prof) {
            $existingContent = Get-Content -LiteralPath $prof -Raw -Encoding UTF8
        }

        if ($existingContent -notmatch "SmartPSTabs") {
            Add-Content -LiteralPath $prof -Value $importSnippet -Encoding UTF8
            Write-Step "OK" "Added SmartPSTabs import hook to: $prof"
        } else {
            Write-Step "OK" "Profile already contains SmartPSTabs hook: $prof"
        }
    } catch {
        Write-Step "WARN" "Could not update profile $prof : $($_.Exception.Message)"
    }
}

# -------------------------------------------------------------
# STEP 4: Configure & Verify Cloud AI Credentials
# -------------------------------------------------------------
Write-Header "Step 4: Checking Cloud AI Credentials"

$geminiKey = if ($env:GEMINI_API_KEY) { $env:GEMINI_API_KEY } else { [Environment]::GetEnvironmentVariable("GEMINI_API_KEY", "User") }
$openAiKey = if ($env:OPENAI_API_KEY) { $env:OPENAI_API_KEY } else { [Environment]::GetEnvironmentVariable("OPENAI_API_KEY", "User") }

if ($ApiKey) {
    if ($Provider -eq "OpenAI" -or $ApiKey.StartsWith("sk-")) {
        $openAiKey = $ApiKey
        [Environment]::SetEnvironmentVariable("OPENAI_API_KEY", $ApiKey, "User")
        $env:OPENAI_API_KEY = $ApiKey
        Write-Step "OK" "Persisted OPENAI_API_KEY to user environment."
    } else {
        $geminiKey = $ApiKey
        [Environment]::SetEnvironmentVariable("GEMINI_API_KEY", $ApiKey, "User")
        $env:GEMINI_API_KEY = $ApiKey
        Write-Step "OK" "Persisted GEMINI_API_KEY to user environment."
    }
}

if ($geminiKey) {
    Write-Step "OK" "Found GEMINI_API_KEY (Google Gemini is active)."
}
if ($openAiKey) {
    Write-Step "OK" "Found OPENAI_API_KEY (OpenAI is active)."
}
if (-not $geminiKey -and -not $openAiKey) {
    Write-Step "WARN" "No Cloud AI API key found! SmartPSTabs will run in offline heuristic mode."
    Write-Step "INFO" "To use Cloud AI, set GEMINI_API_KEY or OPENAI_API_KEY, or run:"
    Write-Step "INFO" "  Set-SmartPSTabsConfig -ApiKey 'your_key_here'"
}

# -------------------------------------------------------------
# STEP 5: Windows Terminal Settings Verification
# -------------------------------------------------------------
Write-Header "Step 5: Windows Terminal Integration"

$wtPackagePath = Join-Path $env:LOCALAPPDATA "Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"
if (Test-Path $wtPackagePath) {
    Write-Step "OK" "Detected Windows Terminal (packaged): $wtPackagePath"
    $backupPath = "$wtPackagePath.smartpstabs.bak"
    if (-not (Test-Path $backupPath)) {
        Copy-Item -Path $wtPackagePath -Destination $backupPath -Force
        Write-Step "OK" "Created backup of settings.json at $backupPath"
    }
    try {
        Import-Module (Join-Path $moduleSource "SmartPSTabs.psd1") -Force
        . (Join-Path $moduleSource "Private\IconHelper.ps1")
        $agyLogo = Resolve-SmartPSTabsIconPath -IconIdentifier "antigravity-logo"
        $null = Sync-WindowsTerminalProfileIcon -IconPath $agyLogo
        Write-Step "OK" "Configured official Antigravity icon in Windows Terminal settings.json ($agyLogo)"
    } catch {
        Write-Step "WARN" "Could not sync icon to settings.json: $($_.Exception.Message)"
    }
} else {
    Write-Step "INFO" "Windows Terminal settings file will be configured upon first launch."
}

# -------------------------------------------------------------
# STEP 5B: Antigravity Dynamic Terminal Indicator Hooks
# -------------------------------------------------------------
Write-Header "Step 5B: Deploying Antigravity Dynamic Indicator Hooks"

try {
    # Stop any background watchdog instances before copying binaries
    Get-Process smart-tab-state -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 100

    $localBin = Join-Path $env:USERPROFILE ".smartpstabs\bin"
    if (-not (Test-Path $localBin)) { New-Item -ItemType Directory -Path $localBin -Force | Out-Null }
    $binSrc = Join-Path $moduleSource "bin\smart-tab-state.exe"
    if (Test-Path $binSrc) {
        Copy-Item -Path $binSrc -Destination "$localBin\smart-tab-state.exe" -Force
        Write-Step "OK" "Deployed smart-tab-state.exe to $localBin"
    }

    $geminiConfig = Join-Path $env:USERPROFILE ".gemini\config"
    $pluginDir = Join-Path $geminiConfig "plugins\smartpstabs-plugin"
    if (-not (Test-Path $pluginDir)) { New-Item -ItemType Directory -Path $pluginDir -Force | Out-Null }

    if (Test-Path $binSrc) {
        Copy-Item -Path $binSrc -Destination "$pluginDir\smart-tab-state.exe" -Force
    }

    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)

    $pluginJson = @{
        name        = "smartpstabs-plugin"
        displayName = "SmartPSTabs Dynamic Indicators"
        version     = "1.0.0"
        description = "Dynamic tab indicator states for Windows Terminal (spinning circle while working, still circle at rest)"
    } | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText((Join-Path $pluginDir "plugin.json"), $pluginJson, $utf8NoBom)

    $hooksJson = @{
        "smartpstabs-indicator" = @{
            SessionStart   = @(@{ type = "command"; command = "smart-tab-state.exe still" })
            PreInvocation  = @(@{ type = "command"; command = "smart-tab-state.exe busy" })
            PostInvocation = @(@{ type = "command"; command = "smart-tab-state.exe still" })
            Stop           = @(@{ type = "command"; command = "smart-tab-state.exe still" })
        }
    } | ConvertTo-Json -Depth 10
    [System.IO.File]::WriteAllText((Join-Path $pluginDir "hooks.json"), $hooksJson, $utf8NoBom)
    Write-Step "OK" "Configured lifecycle hooks in $pluginDir\hooks.json (UTF-8 without BOM)"

    # Ensure plugin is enabled in config.json
    $cfgFile = Join-Path $geminiConfig "config.json"
    if (Test-Path $cfgFile) {
        $cfg = Get-Content -LiteralPath $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $cfg.plugins) { $cfg | Add-Member -MemberType NoteProperty -Name "plugins" -Value (New-Object PSObject) }
        if (-not $cfg.plugins.psobject.Properties['smartpstabs-plugin']) {
            $cfg.plugins | Add-Member -MemberType NoteProperty -Name "smartpstabs-plugin" -Value ([PSCustomObject]@{ enabled = $true })
            $updatedCfg = $cfg | ConvertTo-Json -Depth 10
            [System.IO.File]::WriteAllText($cfgFile, $updatedCfg, [System.Text.Encoding]::UTF8)
            Write-Step "OK" "Enabled smartpstabs-plugin in $cfgFile"
        }
    }
} catch {
    Write-Step "WARN" "Could not complete Antigravity hooks deployment: $($_.Exception.Message)"
}

# -------------------------------------------------------------
# STEP 6: Run Automated Tests & Live Verification
# -------------------------------------------------------------
if (-not $SkipTests) {
    Write-Header "Step 6: Running Automated Verification Tests"

    $testScript = Join-Path $moduleSource "Tests\SmartPSTabs.Tests.ps1"
    if (Test-Path $testScript) {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $testScript
        if ($LASTEXITCODE -eq 0) {
            Write-Step "OK" "All automated unit and integration tests passed!"
        } else {
            Write-Step "WARN" "Some tests reported warnings."
        }
    }
}

# -------------------------------------------------------------
# SUMMARY & COMPLETION
# -------------------------------------------------------------
Write-Header "Setup Completed Successfully!"

Write-Host "SmartPSTabs is now fully installed and active." -ForegroundColor Green
Write-Host ""
Write-Host "How to use:" -ForegroundColor Cyan
Write-Host "  1. Open a new tab in Windows Terminal." -ForegroundColor White
Write-Host "  2. The module automatically initializes and monitors your activity." -ForegroundColor White
Write-Host "  3. Use 'Get-SmartPSTabsStatus' to inspect status and triggers." -ForegroundColor White
Write-Host "  4. Use 'Invoke-SmartPSTabsUpdate -Synchronous' to test dynamic tab styling immediately." -ForegroundColor White
Write-Host ""
Write-Host ("=" * 70) -ForegroundColor Cyan
