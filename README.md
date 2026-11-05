# SmartPSTabs

> **Intelligent, Dynamic Tab Management for Windows Terminal powered by Cloud AI (Google Gemini & OpenAI)**

`SmartPSTabs` is a PowerShell module engineered specifically for **Windows Terminal**. It dynamically updates your active tab's **title**, **color**, and **iconography** based on your ongoing developer shell activity.

It executes asynchronously using **PowerShell background Runspaces**, guaranteeing **zero lag, zero command-line freezing, and instant prompt responsiveness**.

---

## 🎨 The 8-Color Semantic Taxonomy & Design Concept

Every tab color has a deliberate cognitive purpose, allowing you to instantly identify workspace context across multiple open tabs at a single glance:

| Color | Hex | Name | Semantic Purpose & Activity |
| :---: | :---: | :--- | :--- |
| 🟣 | `#BD93F9` | **Cosmic Violet** | **AI Agent / Antigravity (`agy`)** — Signifies autonomous agent tasks, deep LLM reasoning, and interactive prompt sessions. |
| 🟠 | `#F05032` | **Git Ember** | **Git / Version Control** — Indicates repository operations, active branches, commits, rebases, and PR reviews. |
| 🔵 | `#00E5FF` | **DSP Cyan** | **Audio / DSP / Synthesizers** — High-frequency cyan reserved for audio engineering, JUCE, VST/CLAP plugins, and Faust DSP. |
| 🟡 | `#F1FA8C` | **Solar Gold** | **Python / Data Science** — High-contrast warmth for PyTorch, NumPy, Jupyter, and Python environments. |
| 🟢 | `#50FA7B` | **Mint Runtime** | **Dev Servers / Live Watchers** — Represents active runtimes, Vite, Next.js, Node.js, and background servers. |
| 🔷 | `#61AFEF` | **Azure Sky** | **Dev / Build / PowerShell** — Clean, focused default workspace for compiling, testing, and general shell work. |
| 🔘 | `#64748B` | **Ghost Slate** | **Sandboxes / Temp / Scratchpads** — Subdued neutral tone for temporary directories and scratch work so they don't distract. |
| 🔴 | `#FF5555` | **Crimson Alert** | **Errors / Exit Failures** — Immediate visual alert when a build fails or an abnormal exit code is detected. |

---

## 🏷️ The 3-Token Title Taxonomy

Tab titles adhere to a compact 3-token taxonomy (maximum 18–20 characters) rendered crisply by Windows Terminal's DirectWrite engine:

```
[Glyph] [DOMAIN_TAG]: [ContextLeaf] [(Status)]
```

### Examples:
- 🤖 `AGY: SmartTabs` (Cosmic Violet)
- 🌿 `GIT: SmartPSTabs (main)` (Git Ember)
- 🎧 `DSP: FilterPlugin` (DSP Cyan)
- 🐍 `PY: WavTorch` (Solar Gold)
- 📦 `NODE: WebApp (3000)` (Mint Runtime)
- ⚡ `DEV: BuildEngine` (Azure Sky)
- 📂 `BOX: Scratchpad` (Ghost Slate)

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
