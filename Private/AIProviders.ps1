<#
.SYNOPSIS
    Cloud AI provider integrations (Google Gemini & OpenAI) for SmartPSTabs.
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

        # Construct System & User Prompt
        $prompt = @"
Analyze this active developer shell session and generate a dynamic personality for Windows Terminal.
Session Context:
- Current Path: $Path
- Directory Leaf: $FolderName
- Git Context: $(if ($GitInfo) { $GitInfo } else { 'Not a git repository' })
- Last Executed Command: $(if ($LastCommand) { $LastCommand } else { 'Session opened' })
- Recent Command History:
$(if ($RecentCommands) { $RecentCommands } else { '(None yet)' })

Output Requirements:
You must respond with ONLY a single valid JSON object containing EXACTLY these 3 keys:
{
  "tab_name": "A short, clever, contextual 2-4 word title describing the current task (e.g., 'DSP Synth Filter', 'Agy Codebase Refactor', 'Vite React Server', 'Git Rebase Fix', 'Docker Compose Up'). CRITICAL: Do NOT use any unicode or UTF-8 emojis or icons in tab_name.",
  "color": "A hex color code representing the mood/task. Follow these semantic rules:
    - If working with 'agy' or AI agents: MUST be '#BD93F9' (Cosmic Violet).
    - If working with Git: MUST be '#F05032' (Flame Orange).
    - If working with Python / Data: MUST be '#F1FA8C' (Solar Yellow).
    - If working with Audio / DSP / Synths: MUST be '#00E5FF' (Cyan Neon).
    - If debugging / errors: MUST be '#FF5555' (Crimson Alert).
    - If cloud / web / node: MUST be '#61AFEF' (Azure Sky) or '#50FA7B' (Emerald Green).",
  "icon_path": "An icon keyword identifier. Choose from:
    - If working with 'agy' or AI agents: MUST be 'antigravity'.
    - If working with Git: 'git'.
    - If working with Python: 'python'.
    - If coding / building / synths: 'code' or 'antigravity'.
    - Otherwise: 'terminal' or 'agent'.
    CRITICAL: Do NOT use UTF-8 emojis."
}
"@

        $rawJson = $null

        # Call Gemini
        if (($Provider -eq "Gemini" -or $Provider -eq "Auto") -and -not [string]::IsNullOrEmpty($geminiKey)) {
            $candidateModels = @("gemini-3.1-flash-lite", "gemini-3.5-flash", "gemini-flash-latest")
            if ($Model -and $Provider -eq "Gemini") { $candidateModels = @($Model) + $candidateModels }

            foreach ($m in $candidateModels) {
                $url = "https://generativelanguage.googleapis.com/v1beta/models/${m}:generateContent?key=${geminiKey}"
                $body = @{
                    contents = @(@{ parts = @(@{ text = $prompt }) })
                    generationConfig = @{
                        responseMimeType = "application/json"
                        temperature = 0.4
                        maxOutputTokens = 1024
                    }
                } | ConvertTo-Json -Depth 5

                try {
                    $response = Invoke-RestMethod -Uri $url -Method Post -Body $body -ContentType "application/json" -TimeoutSec 6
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
            $body = @{
                model = $openAiModel
                messages = @(
                    @{ role = "system"; content = "You are a concise terminal assistant that returns strict JSON with keys 'tab_name', 'color', 'icon_path'. Never use emojis." },
                    @{ role = "user"; content = $prompt }
                )
                response_format = @{ type = "json_object" }
                temperature = 0.4
                max_tokens = 500
            } | ConvertTo-Json -Depth 5

            try {
                $response = Invoke-RestMethod -Uri $url -Method Post -Headers $headers -Body $body -ContentType "application/json" -TimeoutSec 8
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
                    # Strip any accidental unicode emojis just in case
                    $result.TabName = ($parsed.tab_name -replace '[\uD800-\uDBFF][\uDC00-\uDFFF]', '' -replace '[^\u0000-\u007F]+', '').Trim()
                    if ([string]::IsNullOrWhiteSpace($result.TabName)) {
                        $result.TabName = $parsed.tab_name
                    }
                }
                if ($parsed.color) {
                    $result.Color = $parsed.color
                }
                if ($parsed.icon_path) {
                    $result.IconPath = $parsed.icon_path
                }
                $result.Success = $true
            } catch {
                $result.Error = "JSON parse error: $($_.Exception.Message)"
            }
        }

        # Fallback Heuristics if API call failed or no API key available
        if (-not $result.Success) {
            $result.Source = "Fallback"
            $result.Success = $true

            if ($LastCommand -match '\b(agy|gemini|claude|copilot|antigravity)\b') {
                $result.TabName = "Agent: $FolderName"
                $result.Color = "#BD93F9" # Purple
                $result.IconPath = "antigravity"
            } elseif ($GitInfo) {
                $result.TabName = "Git: $FolderName"
                $result.Color = "#F05032" # Git Orange
                $result.IconPath = "git"
            } elseif ($LastCommand -match '\b(python|pytest|pip|conda)\b') {
                $result.TabName = "Py: $FolderName"
                $result.Color = "#3572A5" # Python Blue
                $result.IconPath = "python"
            } elseif ($LastCommand -match '\b(npm|node|yarn|pnpm|bun)\b') {
                $result.TabName = "Node: $FolderName"
                $result.Color = "#50FA7B" # Green
                $result.IconPath = "code"
            } else {
                $result.TabName = "Terminal: $FolderName"
                $result.Color = "#61AFEF" # Cyan
                $result.IconPath = "terminal"
            }
        }

        return $result
    }
}
