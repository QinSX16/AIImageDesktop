$ErrorActionPreference = "Stop"

$configPath = Join-Path $PSScriptRoot "ai-image.config.txt"

if (Test-Path $configPath) {
    return
}

$defaultConfig = @"
# AI image generator config
# Fill API_KEY first. Keep it private.

API_KEY=
BASE_URL=https://api.openai.com/v1
USER_AGENT=AIImageDesktop/1.0
MODEL=gpt-image-2
SIZE=1024x1024
QUALITY=medium
OUTPUT_FORMAT=png
OUTPUT_DIR=%USERPROFILE%\Desktop\AI-Images
OUTPUT_PREFIX=image
OPEN_AFTER_SAVE=true
SHOW_PROMPT=true
MAX_DOWNLOAD_MB=100
DISABLE_KEEP_ALIVE=true
RETRY_COUNT=2
RETRY_DELAY_SECONDS=3

# Optional prompt helpers. Leave blank if you do not need them.
PROMPT_PREFIX=
PROMPT_SUFFIX=
"@

Set-Content -Path $configPath -Value $defaultConfig -Encoding UTF8
