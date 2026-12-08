# SmartPSTabs

> **Intelligent, Dynamic Tab Management for Windows Terminal powered by Cloud AI (Google Gemini & OpenAI)**

`SmartPSTabs` is a PowerShell module engineered specifically for **Windows Terminal**. It dynamically updates your active tab's **title**, **color**, and **iconography** based on your ongoing developer shell activity.

It executes asynchronously using **PowerShell background Runspaces**, guaranteeing **zero lag, zero command-line freezing, and instant prompt responsiveness**.

---

## 🎨 The 2-Class Semantic Taxonomy & Design Concept

Every tab belongs to one of two clean, high-contrast classes so you can instantly tell agent sessions apart from regular terminal tabs:

| Color | Hex | Name | Class & Purpose |
| :---: | :---: | :--- | :--- |
| 🟣 | `#BD93F9` | **Cosmic Violet** | **`AGY` (Antigravity Agent)** — Active `agy` sessions with dynamic live status indicators and condensed conversation purpose titles. |
| 🔷 | `#61AFEF` | **Azure Sky** | **`DEV` (Terminal / Workspace)** — All regular PowerShell and terminal tabs across any project or directory. |

---

## 🏷️ Title Taxonomy

Tab titles are capped at **23 characters** so they always stay crisp and readable in Windows Terminal:

```text
[CLASS]: [Concise Context]
```

### Examples:
- `AGY: SmartPSTabs` (Cosmic Violet `#BD93F9`)
- `AGY: ESP32 Pool` (Cosmic Violet `#BD93F9`)
- `DEV: VST-Synth-V1` (Azure Sky `#61AFEF`)
- `DEV: DataModel` (Azure Sky `#61AFEF`)

---

## 🚀 Key Architectural Innovations

### 1. First-Class Native `agy` Command Wrapper
When running interactive CLI tools like `agy`:
- **Pre-Execution Hook**: Instantly applies `🤖 AGY: <Folder>` and `#BD93F9` *before* the child process spawns (< 0.5ms).
- **Clean Console Handoff**: Yields standard input, output, and cursor 100% cleanly to `agy.exe`.
- **Post-Execution Hook**: Clears progress rings and immediately re-evaluates the tab styling when the agent exits.

### 2. Elimination of Stuck Loading Spinners
- Tabs are styled **instantly and synchronously** (< 0.5ms) using local heuristics upon every prompt.
- Background AI queries refine the title and color silently in the background **without ever emitting open-ended indeterminate spinners (`OSC 9;4;3;0`)**.
- Every prompt render emits `OSC 9;4;0;0` to guarantee that external commands or aborted tasks never leave an orphaned progress circle.

### 3. DirectWrite Per-Tab Iconography
- Windows Terminal does not support setting per-tab raster icons (.ico/.png) via ANSI escape sequences (GitHub Issue #1868). Mutating `settings.json` dynamically alters the profile globally across all tabs.
- `SmartPSTabs` sets the base profile icon in `settings.json` permanently to `antigravity.ico`, ensuring all new PowerShell tabs start with Antigravity branding.
- Dynamic per-tab iconography is provided via high-definition **DirectWrite Unicode glyphs and badges** embedded directly into the tab title string (`OSC 0` / `OSC 2`).

### 4. Zero Keystroke Injection & Tab Safety
- Keystroke injection (`SendKeys`) is completely eliminated. Active REPLs, interactive CLI agents, and text editors are protected against input stream corruption.
- Triggers use **session-isolated in-memory state** ($PID, $ExecutionContext, session-local history), completely eliminating cross-tab history contamination.

---

## 📦 Installation & Setup

### Automated Setup
From this directory, run:
```powershell
.\Setup.cmd
```
Or directly in PowerShell:
```powershell
.\Setup.ps1
```

The script automatically:
1. Configures ExecutionPolicy to `RemoteSigned`.
2. Installs `SmartPSTabs` into your PowerShell module directories.
3. Sets up `$PROFILE` to import `SmartPSTabs` automatically on every new tab.
4. Verifies Cloud AI credentials (`GEMINI_API_KEY` or `OPENAI_API_KEY`).
5. Configures Windows Terminal's default profile icon to `antigravity.ico`.
6. Executes all 40 automated unit and integration tests.

---

## 🔄 Activating on Tabs

- **New Tabs & Restored Sessions**: Every new tab, split pane (`Alt+Shift+D`), or restored session (`reopen-all`) automatically initializes `SmartPSTabs` from line 0.
- **Already-Open Idle Tabs**: Simply switch to any idle tab and press `Enter` or run `. $PROFILE`.
- **Active Agent Sessions**: Tabs currently executing `agy` are safely protected from interference and will adopt `SmartPSTabs` styling the moment they return to a prompt.

---

## 🛠️ Cmdlet Reference

| Cmdlet | Description |
| :--- | :--- |
| `Enable-SmartPSTabs` | Hooks the prompt function and activates dynamic tab tracking. |
| `Disable-SmartPSTabs [-ResetTab]` | Restores your original prompt function and cleans up background tasks. |
| `Invoke-SmartPSTabsUpdate [-Synchronous]` | Triggers an immediate AI analysis and tab update. |
| `Get-SmartPSTabsStatus` | Displays diagnostics: session age, command counter, cooldown, active provider, and last applied tab styling. |
| `Set-SmartPSTabsConfig` | Configures provider, API key, model, cooldown, and debug logging. |
| `Test-SmartPSTabsAi` | Tests the Cloud AI connection and prints raw JSON + generated ANSI sequences. |
| `Set-WindowsTerminalTab` | Manually overrides tab title and color via ANSI codes. |
| `agy` | Native wrapper that launches `agy.exe` with automatic tab styling hooks. |
