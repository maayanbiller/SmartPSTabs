# SmartPSTabs

> **Intelligent, Dynamic Tab Management for Windows Terminal powered by Cloud AI (Google Gemini & OpenAI)**

`SmartPSTabs` is a PowerShell module designed specifically for **Windows Terminal**. It dynamically updates your active tab's **title**, **color**, and **icon** based on what you are doing in your shell session.

It runs in an asynchronous **PowerShell background Runspace**, ensuring **zero lag, zero freezing, and instant prompt responsiveness**.

---

## Key Features

### 1. Smart Activity Triggers
Hooks safely into your PowerShell `prompt` function without modifying or breaking existing prompt customizations (such as Git status, themes, or custom paths). An AI update is only requested when **at least ONE** of the following conditions is met:

1. **New Session Window**: The shell session started within the last 3 minutes.
2. **Command Volume**: The user has executed 5 commands since the last update (tracked via `$global:CommandCounter`).
3. **Agent Interaction**: The last executed command (checked via `Get-History -Count 1`) contains agent CLI tools like `agy`, `gemini`, `claude`, etc.
4. **Path Change**: The working directory (`$PWD`) has changed.

### 2. Zero-Lag Background Execution (Runspaces)
The module never uses heavy process-based background jobs that cause console stutter. Instead, it leverages **in-process .NET Runspaces** (`[System.Management.Automation.PowerShell]::Create().BeginInvoke()`).
- Background worker execution returns in `< 1ms` to the interactive prompt.
- Network API calls and JSON parsing occur entirely on background threadpool threads.
- When the job finishes, the results are applied asynchronously on the next prompt render.

### 3. Intelligent Cloud AI Outputs
Sends current directory, folder name, recent command history, last command, and git branch to the Cloud AI model. The API returns a strict JSON object:
```json
{
  "tab_name": "DSP Synth Engine",
  "color": "#00E5FF",
  "icon_path": "antigravity"
}
```
- **Tab Name**: Short, clever, 2–4 words reflecting your current task. **No UTF-8 emojis**.
- **Color**: Contextual RGB/Hex color code.
- **Icon**: Non-UTF icon identifier or physical file path (`.ico` / `.png`). Bundles Antigravity, Agent, Terminal, Git, Python, and Code badges.

### 4. Rate Limiting Safety
Enforces a hard **15-second cooldown** (`$global:SmartPSTabs_CooldownSeconds = 15`) and active-job guards. Even if you rapid-fire commands, run tight scripts, or hit Enter repeatedly, the API is never flooded.

### 5. Windows Terminal ANSI Sequences & Icon Workaround
- **Titles**: Emits `OSC 9;9` (`\e]9;9;<Title>\a`), `OSC 0` (`\e]0;<Title>\a`), and `OSC 2` (`\e]2;<Title>\a`), as well as `$Host.UI.RawUI.WindowTitle`.
- **Colors**: Emits `OSC 9;4` (`\e]9;4;<State>;100\a`) to color Windows Terminal's tab header ring (States: 1=Normal/Green/Blue, 2=Error/Red, 3=Indeterminate/Purple/Cyan, 4=Warning/Yellow) and Truecolor `OSC 4` slot 264 (`\e]4;264;rgb:R/G/B\a`).
- **Icons (Non-UTF Workaround)**:
  - Emits `OSC 1` (`\e]1;<Path>\a`) with the resolved physical `.ico` / `.png` file path.
  - Features real-time **Windows Terminal `settings.json` Profile Sync**: Automatically updates the active profile's `"icon"` property to the resolved raster image. Windows Terminal hot-reloads `settings.json` instantly, switching the tab icon dynamically without requiring emojis!

---

## Installation & Setup

### 1. Import the Module
In your PowerShell console (or add to `$PROFILE`):

```powershell
Import-Module "C:\Users\maaya\Projects\SmartPSTabs"
```

To auto-load on every new terminal session:
```powershell
# In $PROFILE
Import-Module "C:\Users\maaya\Projects\SmartPSTabs"
```

### 2. Configure API Keys
The module automatically detects existing environment variables:
- `GEMINI_API_KEY` (Google Gemini)
- `OPENAI_API_KEY` (OpenAI)

You can also explicitly set or switch providers:
```powershell
# Use Gemini
Set-SmartPSTabsConfig -Provider Gemini -ApiKey "YOUR_GEMINI_KEY"

# Use OpenAI
Set-SmartPSTabsConfig -Provider OpenAI -ApiKey "YOUR_OPENAI_KEY"

# Adjust cooldown (e.g. 20 seconds)
Set-SmartPSTabsConfig -CooldownSeconds 20
```

Settings are persisted across sessions in `~/.smartpstabs/config.json`.

---

## Cmdlet Reference

| Cmdlet | Description |
| :--- | :--- |
| `Enable-SmartPSTabs` | Hooks the prompt function and activates dynamic tab tracking. |
| `Disable-SmartPSTabs [-ResetTab]` | Restores your original prompt function and cleans up background tasks. |
| `Invoke-SmartPSTabsUpdate [-Synchronous]` | Manually triggers an immediate AI analysis and tab update. |
| `Get-SmartPSTabsStatus` | Displays real-time diagnostics: session age, command counter, cooldown, active provider, last applied tab name, color, and icon. |
| `Set-SmartPSTabsConfig` | Configures provider, API key, model, cooldown, profile sync, and debug logging. |
| `Test-SmartPSTabsAi` | Tests the Cloud AI connection and prints raw JSON + generated ANSI sequences. |
| `Set-WindowsTerminalTab` | Directly sets tab title, color, and icon via ANSI codes without calling AI. |

---

## Testing

Run the included automated test suite:

```powershell
powershell.exe -ExecutionPolicy Bypass -File "C:\Users\maaya\Projects\SmartPSTabs\Tests\SmartPSTabs.Tests.ps1"
```
All 38 test assertions verify trigger conditions, cooldown safety, ANSI escape strings, runspace execution speed, and live API connectivity.
