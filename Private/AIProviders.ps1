<#
.SYNOPSIS
    Cloud AI provider integrations (Google Gemini & OpenAI) with robust offline heuristics for SmartPSTabs.
#>

function Get-SmartPSTabsAIWorkerScript {
    <#
    .SYNOPSIS
        Returns the self-contained scriptblock to be executed inside the background Runspace.
    #>
    return {
        param(
            [string]$Provider,
            [string]$ApiKey,
            [string]$Model,
            [string]$Path,
            [string]$FolderName,
            [string]$GitInfo,
            [string]$RecentCommands,
            [string]$LastCommand,
            [string]$IconsDir
        )

        # Ensure TLS 1.2 for .NET Framework in Windows PowerShell 5.1
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12

        # Enforce UTF-8 streams inside the background runspace
        $OutputEncoding = [System.Text.Encoding]::UTF8
        try {
            if ([Console]::OutputEncoding.CodePage -ne 65001) {
                [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
            }
        } catch { }

        $result = @{
            Success   = $false
            TabName   = ""
            Color     = ""
            IconPath  = ""
            Provider  = $Provider
            Model     = $Model
            Error     = ""
            Source    = "AI"
        }

        # Resolve API keys for both providers
        $geminiKey = if ($ApiKey -and -not $ApiKey.StartsWith("sk-")) { $ApiKey } elseif ($env:GEMINI_API_KEY) { $env:GEMINI_API_KEY } else { "" }
        $openAiKey = if ($ApiKey -and $ApiKey.StartsWith("sk-")) { $ApiKey } elseif ($env:OPENAI_API_KEY) { $env:OPENAI_API_KEY } else { "" }

        if (-not $Provider -or $Provider -eq "Auto") {
            if ($geminiKey) { $Provider = "Gemini" }
            elseif ($openAiKey) { $Provider = "OpenAI" }
            else { $Provider = "Fallback" }
        }

        # Construct System & User Prompt with explicit Bilingual/Hebrew handling guidelines
        $prompt = @"
Analyze this active developer shell session and generate a dynamic personality for Windows Terminal.
Session Context:
- Current Path: $Path
- Directory Leaf: $FolderName
- Git Context: $(if ($GitInfo) { $GitInfo } else { 'Not a git repository' })
- Last Executed Command: $(if ($LastCommand) { $LastCommand } else { 'Session opened' })
- Recent Command History:
$(if ($RecentCommands) { $RecentCommands } else { '(None yet)' })

Bilingual & International Context Guidelines:
- The user operates in bilingual / international environments (e.g., Hebrew Windows OneDrive folders like 'מסמכים' for Documents, university projects, or bilingual codebases).
- If encountering standard localized folders like 'מסמכים', interpret them correctly as 'Documents' (e.g. 'BGU Documents', 'Personal Docs').
- Generate clean, concise, professional English titles (or appropriate transliteration/context) reflecting the actual task or workspace.
- Never output question marks '???' or mangle non-ASCII characters.

Output Requirements:
You must respond with ONLY a single valid JSON object containing EXACTLY these 4 keys:
{
  "glyph": "A single representative Unicode emoji: '🤖' for AI/agent, '🌿' for Git, '🎧' for Audio/DSP, '🐍' for Python, '📦' for Node/Web, '⚡' for Dev/Code, '📂' for Folder/Scratch, '🚨' for Error.",
  "tab_name": "A short, crisp title (max 18 chars) formatted strictly as '[DOMAIN_TAG]: [Context]' (e.g. 'AGY: SmartTabs', 'GIT: Main', 'DSP: Filter', 'PY: Torch', 'NODE: Server', 'DEV: App', 'BOX: Scratch').",
  "color": "A hex color code strictly from this 8-color semantic palette:
    - AI Agent / agy: '#BD93F9' (Cosmic Violet)
    - Git / repo: '#F05032' (Git Ember)
    - Audio / DSP / synth: '#00E5FF' (DSP Cyan)
    - Python / data: '#F1FA8C' (Solar Gold)
    - Node / web / dev server: '#50FA7B' (Mint Runtime)
    - Dev / build / powershell: '#61AFEF' (Azure Sky)
    - Scratch / temp / idle: '#64748B' (Ghost Slate)
    - Error / alert: '#FF5555' (Crimson Alert)",
  "icon_path": "One of: 'antigravity', 'git', 'python', 'code', 'terminal', 'agent'."
}
"@

        $rawJson = $null

        # Call Gemini
        if (($Provider -eq "Gemini" -or $Provider -eq "Auto") -and -not [string]::IsNullOrEmpty($geminiKey)) {
            $candidateModels = @("gemini-3.5-flash", "gemini-3.1-flash-lite", "gemini-3-flash-preview", "gemini-3.8-flash")
            if ($Model -and $Provider -eq "Gemini") { $candidateModels = @($Model) + $candidateModels }

            foreach ($m in $candidateModels) {
                $url = "https://generativelanguage.googleapis.com/v1beta/models/${m}:generateContent?key=${geminiKey}"
                $bodyObj = @{
                    contents = @(@{ parts = @(@{ text = $prompt }) })
                    generationConfig = @{
                        responseMimeType = "application/json"
                        temperature = 0.4
                        maxOutputTokens = 1024
                    }
                }
                $bodyJson = $bodyObj | ConvertTo-Json -Depth 5
                $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($bodyJson)

                try {
                    $response = Invoke-RestMethod -Uri $url -Method Post -Body $bodyBytes -ContentType "application/json; charset=utf-8" -TimeoutSec 6
                    if ($response.candidates -and $response.candidates[0].content.parts[0].text) {
                        $rawJson = $response.candidates[0].content.parts[0].text
                        $result.Provider = "Gemini"
                        $result.Model = $m
                        $result.Error = ""
                        break
                    }
                } catch {
                    $result.Error = $_.Exception.Message
                }
            }
        }

        # Call OpenAI (either primary or fallback)
        if (-not $rawJson -and ($Provider -eq "OpenAI" -or $Provider -eq "Auto") -and -not [string]::IsNullOrEmpty($openAiKey)) {
            $openAiModel = if ($Model -and $Provider -eq "OpenAI") { $Model } else { "gpt-4o-mini" }
            $url = "https://api.openai.com/v1/chat/completions"
            $headers = @{
                "Authorization" = "Bearer $openAiKey"
            }
            $bodyObj = @{
                model = $openAiModel
                messages = @(
                    @{ role = "system"; content = "You are a concise terminal assistant that returns strict JSON with keys 'tab_name', 'color', 'icon_path'. Support bilingual and Hebrew directory names (e.g., 'מסמכים' -> Documents) cleanly without question marks. Never use emojis." },
                    @{ role = "user"; content = $prompt }
                )
                response_format = @{ type = "json_object" }
                temperature = 0.4
                max_tokens = 500
            }
            $bodyJson = $bodyObj | ConvertTo-Json -Depth 5
            $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($bodyJson)

            try {
                $response = Invoke-RestMethod -Uri $url -Method Post -Headers $headers -Body $bodyBytes -ContentType "application/json; charset=utf-8" -TimeoutSec 8
                if ($response.choices -and $response.choices[0].message.content) {
                    $rawJson = $response.choices[0].message.content
                    $result.Provider = "OpenAI"
                    $result.Model = $openAiModel
                    $result.Error = ""
                }
            } catch {
                $result.Error = $_.Exception.Message
            }
        }

        # Parse JSON
        if ($rawJson) {
            try {
                # Extract the JSON block matching {...}
                $jsonMatch = [regex]::Match($rawJson, '(?s)\{.*\}')
                $jsonToParse = if ($jsonMatch.Success) { $jsonMatch.Value.Trim() } else { $rawJson.Trim() }

                $parsed = ConvertFrom-Json -InputObject $jsonToParse
                
                if ($parsed.tab_name) {
                    $cleanName = [string]$parsed.tab_name
                    # Remove ANSI escape sequences
                    $cleanName = [regex]::Replace($cleanName, "\x1B(?:[@-Z\\-_]|\[[0-?]*[ -/]*[@-~]|\].*?(?:\x07|\x1B\\))", "")
                    # Remove control characters
                    $cleanName = [regex]::Replace($cleanName, "[\x00-\x1F\x7F]", "")
                    # Normalize whitespace
                    $cleanName = [regex]::Replace($cleanName, "\s+", " ").Trim()

                    $glyph = if ($parsed.glyph) { [string]$parsed.glyph.Trim() } else { "" }
                    if ($glyph -and -not $cleanName.StartsWith($glyph)) {
                        $cleanName = "$glyph $cleanName"
                    }

                    if ([string]::IsNullOrWhiteSpace($cleanName)) {
                        $cleanName = $parsed.tab_name.Trim()
                    }
                    $result.TabName = $cleanName
                }
                if ($parsed.color) {
                    $cleanColor = [string]$parsed.color.Trim()
                    if ($cleanColor -match '^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6})$') {
                        $result.Color = $cleanColor
                    } else {
                        $result.Color = "#61AFEF"
                    }
                }
                if ($parsed.icon_path) {
                    $result.IconPath = [string]$parsed.icon_path.Trim()
                }
                $result.Success = $true
            } catch {
                $result.Error = "JSON parse error: $($_.Exception.Message)"
            }
        }

        # Fallback Heuristics if API call failed, no key available, or rate limited
        if (-not $result.Success -or [string]::IsNullOrWhiteSpace($result.TabName)) {
            $result.Source = "Fallback"
            $result.Success = $true

            # 1. Translate known Hebrew Windows special folders safely without encoding issues
            $cleanFolder = $FolderName
            if ($cleanFolder -match '(?i)(documents|\u05de\u05e1\u05de\u05db\u05d9\u05dd)') {
                $cleanFolder = "Documents"
            } elseif ($cleanFolder -match '(?i)(desktop|\u05e9\u05d5\u05dc\u05d7\u05df)') {
                $cleanFolder = "Desktop"
            } elseif ($cleanFolder -match '(?i)(downloads|\u05d4\u05d5\u05e8\u05d3\u05d5\u05ea)') {
                $cleanFolder = "Downloads"
            } elseif ($cleanFolder -match '(?i)(pictures|\u05ea\u05de\u05d5\u05e0\u05d5\u05ea)') {
                $cleanFolder = "Pictures"
            } elseif ($cleanFolder -match '(?i)(music|\u05de\u05d5\u05d6\u05d9\u05e7\u05d4)') {
                $cleanFolder = "Music"
            } elseif ($cleanFolder -match '(?i)(videos|\u05e1\u05e8\u05d8\u05d5\u05e0\u05d9\u05dd)') {
                $cleanFolder = "Videos"
            }
            if ([string]::IsNullOrWhiteSpace($cleanFolder)) {
                $cleanFolder = "Workspace"
            }

            # Combined context for heuristic matching
            $allContext = "$LastCommand `n $RecentCommands `n $Path"

            # 2. Antigravity / AI Agent session detection
            $isAgent = ($allContext -match '\b(agy|antigravity|gemini|claude|copilot|cursor|chatgpt)\b') -or
                       ($Path -match '(?i)[\\/](\.gemini|\.antigravity|antigravity-cli|brain)[\\/]?')

            # 3. Audio / DSP / Synth / VST project detection
            $isAudioSynth = ($allContext -match '(?i)\b(synth|dsp|vst|vst3|clap|juce|audio|faust|csound|supercollider|maxmsp|pedal|oscillator|filter|midi|wav)\b') -or
                            ($FolderName -match '(?i)(synth|dsp|vst|juce|audio|sound|plugin|pedal|oscillator|filter)')

            if (-not $isAudioSynth -and (Test-Path -LiteralPath $Path)) {
                try {
                    $hasAudio = [bool](Get-ChildItem -LiteralPath $Path -Filter "*.*" -ErrorAction SilentlyContinue |
                        Where-Object { $_.Extension -match '(?i)^\.(vst3|clap|juce|csd|pd|dsp|wav)$' } |
                        Select-Object -First 1)
                    if ($hasAudio) { $isAudioSynth = $true }
                } catch { }
            }

            # 4. Git repository & branch detection
            $branchName = ""
            if ($GitInfo -match 'branch:\s*([^\r\n]+)') {
                $branchName = $matches[1].Trim()
            }

            # 5. Python / Virtual Environment / Data Science detection
            $isPython = ($allContext -match '\b(python|pytest|pip|conda|poetry|uv|venv|jupyter|ipython|pandas|torch|scipy|numpy)\b')
            if (-not $isPython -and (Test-Path -LiteralPath $Path)) {
                try {
                    $hasPy = [bool](Get-ChildItem -LiteralPath $Path -ErrorAction SilentlyContinue |
                        Where-Object { $_.Name -match '(?i)^(pyproject\.toml|requirements\.txt|Pipfile|environment\.ya?ml|setup\.py|\.venv|venv)$' } |
                        Select-Object -First 1)
                    if ($hasPy) { $isPython = $true }
                } catch { }
            }

            # 6. Node / React / Web / Frontend detection
            $isNode = ($allContext -match '\b(npm|npx|node|yarn|pnpm|bun|vite|next|react|webpack|tailwind|eslint)\b')
            $nodeName = ""
            if (Test-Path -LiteralPath $Path) {
                $pkgPath = Join-Path $Path "package.json"
                if (Test-Path -LiteralPath $pkgPath) {
                    $isNode = $true
                    try {
                        $pkgRaw = [System.IO.File]::ReadAllText($pkgPath, [System.Text.Encoding]::UTF8)
                        $pkgJson = $pkgRaw | ConvertFrom-Json
                        if ($pkgJson.name) { $nodeName = [string]$pkgJson.name }
                    } catch { }
                } elseif (-not $isNode) {
                    try {
                        $hasNode = [bool](Get-ChildItem -LiteralPath $Path -ErrorAction SilentlyContinue |
                            Where-Object { $_.Name -match '(?i)^(node_modules|tsconfig\.json|vite\.config|next\.config)$' } |
                            Select-Object -First 1)
                        if ($hasNode) { $isNode = $true }
                    } catch { }
                }
            }

            # Glyphs using ConvertFromUtf32 for rock-solid PS 5.1 runtime safety
            $gAgent = [char]::ConvertFromUtf32(0x1F916) # Robot
            $gGit   = [char]::ConvertFromUtf32(0x1F33F) # Branch
            $gAudio = [char]::ConvertFromUtf32(0x1F3A7) # Headphone
            $gPy    = [char]::ConvertFromUtf32(0x1F40D) # Snake
            $gNode  = [char]::ConvertFromUtf32(0x1F4E6) # Package
            $gDev   = [char]::ConvertFromUtf32(0x26A1)  # Voltage
            $gBox   = [char]::ConvertFromUtf32(0x1F4C2) # Folder

            # Apply priority fallback heuristic classification with 3-token taxonomy
            if ($isAgent) {
                $result.TabName = "$gAgent AGY: $cleanFolder"
                $result.Color = "#BD93F9" # Cosmic Violet
                $result.IconPath = "antigravity"
            } elseif ($isAudioSynth) {
                $result.TabName = "$gAudio DSP: $cleanFolder"
                $result.Color = "#00E5FF" # Cyan Neon
                $result.IconPath = "code"
            } elseif ($branchName) {
                $result.TabName = "$gGit GIT: $cleanFolder ($branchName)"
                $result.Color = "#F05032" # Flame Orange
                $result.IconPath = "git"
            } elseif ($isPython) {
                $result.TabName = "$gPy PY: $cleanFolder"
                $result.Color = "#F1FA8C" # Solar Yellow
                $result.IconPath = "python"
            } elseif ($isNode) {
                $nodeLabel = if ($nodeName) { $nodeName } else { $cleanFolder }
                $result.TabName = "$gNode NODE: $nodeLabel"
                $result.Color = "#50FA7B" # Emerald Green
                $result.IconPath = "code"
            } elseif ($cleanFolder -match '(?i)(temp|scratch|sandbox|box|test)') {
                $result.TabName = "$gBox BOX: $cleanFolder"
                $result.Color = "#64748B" # Ghost Slate
                $result.IconPath = "terminal"
            } else {
                $result.TabName = "$gDev DEV: $cleanFolder"
                $result.Color = "#61AFEF" # Azure Sky
                $result.IconPath = "terminal"
            }
        }

        return $result
    }
}
