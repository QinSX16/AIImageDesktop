param(
    [Parameter(Position = 0)]
    [string]$Prompt,

    [string]$Out,
    [string]$Model,
    [string]$Size,
    [string]$Quality,
    [string]$BaseUrl,
    [switch]$Interactive
)

$ErrorActionPreference = "Stop"

try {
    [Console]::InputEncoding = [System.Text.Encoding]::UTF8
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8

    $tlsProtocols = [Net.SecurityProtocolType]::Tls12
    if ([Enum]::GetNames([Net.SecurityProtocolType]) -contains "Tls13") {
        $tlsProtocols = $tlsProtocols -bor [Net.SecurityProtocolType]::Tls13
    }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor $tlsProtocols
}
catch {
    # Older PowerShell hosts may not allow changing console encodings.
}

$configPath = Join-Path $PSScriptRoot "ai-image.config.txt"

function Write-DefaultConfig {
    param([string]$Path)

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

    Set-Content -Path $Path -Value $defaultConfig -Encoding UTF8
}

function Read-SimpleConfig {
    param([string]$Path)

    $config = @{}
    if (-not (Test-Path $Path)) {
        return $config
    }

    foreach ($line in Get-Content -Path $Path -Encoding UTF8) {
        $trimmed = $line.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmed) -or $trimmed.StartsWith("#")) {
            continue
        }

        $idx = $trimmed.IndexOf("=")
        if ($idx -lt 1) {
            continue
        }

        $key = $trimmed.Substring(0, $idx).Trim().ToUpperInvariant()
        $value = $trimmed.Substring($idx + 1).Trim()

        if (($value.StartsWith('"') -and $value.EndsWith('"')) -or ($value.StartsWith("'") -and $value.EndsWith("'"))) {
            $value = $value.Substring(1, $value.Length - 2)
        }

        $config[$key] = $value
    }

    return $config
}

function Get-Setting {
    param(
        [hashtable]$Config,
        [string]$Key,
        [string]$ParameterValue,
        [string]$EnvValue,
        [string]$DefaultValue
    )

    if (-not [string]::IsNullOrWhiteSpace($ParameterValue)) {
        return $ParameterValue
    }

    $upperKey = $Key.ToUpperInvariant()
    if ($Config.ContainsKey($upperKey) -and -not [string]::IsNullOrWhiteSpace($Config[$upperKey])) {
        return $Config[$upperKey]
    }

    if (-not [string]::IsNullOrWhiteSpace($EnvValue)) {
        return $EnvValue
    }

    return $DefaultValue
}

function Expand-OutputPath {
    param([string]$PathValue)

    $expanded = [Environment]::ExpandEnvironmentVariables($PathValue)

    if ($expanded.StartsWith("~")) {
        $expanded = Join-Path $env:USERPROFILE $expanded.Substring(1).TrimStart("\", "/")
    }

    if (-not [System.IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path $PSScriptRoot $expanded
    }

    return $expanded
}

function Convert-ToBool {
    param(
        [string]$Value,
        [bool]$DefaultValue = $false
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $DefaultValue
    }

    switch ($Value.Trim().ToLowerInvariant()) {
        "1" { return $true }
        "true" { return $true }
        "yes" { return $true }
        "y" { return $true }
        "on" { return $true }
        "0" { return $false }
        "false" { return $false }
        "no" { return $false }
        "n" { return $false }
        "off" { return $false }
        default { return $DefaultValue }
    }
}

function Test-HttpsUrl {
    param(
        [string]$Value,
        [string]$Name
    )

    [Uri]$uri = $null
    if ([string]::IsNullOrWhiteSpace($Value) -or -not [Uri]::TryCreate($Value, [UriKind]::Absolute, [ref]$uri)) {
        throw "$Name must be an absolute HTTPS URL."
    }

    if ($uri.Scheme -ne [Uri]::UriSchemeHttps) {
        throw "$Name must start with https:// to avoid leaking API keys."
    }

    if (-not [string]::IsNullOrWhiteSpace($uri.UserInfo)) {
        throw "$Name must not contain username or password."
    }
}

function Sanitize-FileNamePart {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return "image"
    }

    $result = $Value
    foreach ($char in [System.IO.Path]::GetInvalidFileNameChars()) {
        $result = $result.Replace($char, "-")
    }

    $result = $result.Trim()
    if ([string]::IsNullOrWhiteSpace($result)) {
        return "image"
    }

    return $result
}

function Test-TransientError {
    param(
        [string]$ErrorText,
        [object]$Exception
    )

    if ($ErrorText -match "underlying connection was closed|unexpected error occurred on a send|Could not create SSL/TLS secure channel|timed out|timeout|connection was reset|connection was aborted|temporarily unavailable") {
        return $true
    }

    $response = $Exception.Response
    if ($response -and $response.StatusCode) {
        $statusCode = [int]$response.StatusCode
        if ($statusCode -eq 408 -or $statusCode -eq 409 -or $statusCode -eq 425 -or $statusCode -eq 429 -or $statusCode -ge 500) {
            return $true
        }
    }

    return $false
}

if (-not (Test-Path $configPath)) {
    Write-DefaultConfig -Path $configPath
}

$config = Read-SimpleConfig -Path $configPath

$apiKey = Get-Setting -Config $config -Key "API_KEY" -ParameterValue $null -EnvValue $env:OPENAI_API_KEY -DefaultValue $null
$BaseUrl = Get-Setting -Config $config -Key "BASE_URL" -ParameterValue $BaseUrl -EnvValue $env:OPENAI_BASE_URL -DefaultValue "https://api.openai.com/v1"
$userAgent = Get-Setting -Config $config -Key "USER_AGENT" -ParameterValue $null -EnvValue $null -DefaultValue "AIImageDesktop/1.0"
$Model = Get-Setting -Config $config -Key "MODEL" -ParameterValue $Model -EnvValue $null -DefaultValue "gpt-image-2"
$Size = Get-Setting -Config $config -Key "SIZE" -ParameterValue $Size -EnvValue $null -DefaultValue "1024x1024"
$Quality = Get-Setting -Config $config -Key "QUALITY" -ParameterValue $Quality -EnvValue $null -DefaultValue "medium"
$outputFormat = Get-Setting -Config $config -Key "OUTPUT_FORMAT" -ParameterValue $null -EnvValue $null -DefaultValue "png"
$outputDir = Get-Setting -Config $config -Key "OUTPUT_DIR" -ParameterValue $null -EnvValue $null -DefaultValue "%USERPROFILE%\Desktop\AI-Images"
$outputPrefix = Get-Setting -Config $config -Key "OUTPUT_PREFIX" -ParameterValue $null -EnvValue $null -DefaultValue "image"
$promptPrefix = Get-Setting -Config $config -Key "PROMPT_PREFIX" -ParameterValue $null -EnvValue $null -DefaultValue ""
$promptSuffix = Get-Setting -Config $config -Key "PROMPT_SUFFIX" -ParameterValue $null -EnvValue $null -DefaultValue ""
$openAfterSave = Convert-ToBool -Value (Get-Setting -Config $config -Key "OPEN_AFTER_SAVE" -ParameterValue $null -EnvValue $null -DefaultValue "true") -DefaultValue $true
$showPrompt = Convert-ToBool -Value (Get-Setting -Config $config -Key "SHOW_PROMPT" -ParameterValue $null -EnvValue $null -DefaultValue "true") -DefaultValue $true
$maxDownloadMbText = Get-Setting -Config $config -Key "MAX_DOWNLOAD_MB" -ParameterValue $null -EnvValue $null -DefaultValue "100"
$disableKeepAlive = Convert-ToBool -Value (Get-Setting -Config $config -Key "DISABLE_KEEP_ALIVE" -ParameterValue $null -EnvValue $null -DefaultValue "true") -DefaultValue $true
$retryCountText = Get-Setting -Config $config -Key "RETRY_COUNT" -ParameterValue $null -EnvValue $null -DefaultValue "2"
$retryDelaySecondsText = Get-Setting -Config $config -Key "RETRY_DELAY_SECONDS" -ParameterValue $null -EnvValue $null -DefaultValue "3"

if ([string]::IsNullOrWhiteSpace($Prompt)) {
    Write-Host ""
    Write-Host "Please describe the image you want to generate, then press Enter." -ForegroundColor Cyan
    Write-Host "You can type Chinese or English." -ForegroundColor DarkGray
    $Prompt = Read-Host "Image prompt"
}

if ([string]::IsNullOrWhiteSpace($Prompt)) {
    Write-Host ""
    Write-Host "Image prompt is required." -ForegroundColor Yellow
    if ($Interactive) {
        return
    }
    throw "Image prompt is required."
}

if ([string]::IsNullOrWhiteSpace($apiKey) -or $apiKey -eq "put-your-api-key-here") {
    Write-Host ""
    Write-Host "API_KEY is not configured." -ForegroundColor Yellow
    Write-Host "Opening config file. Fill API_KEY, save it, then run again." -ForegroundColor Yellow
    Start-Process notepad.exe $configPath
    if ($Interactive) {
        return
    }
    throw "Please configure API_KEY in $configPath."
}

$BaseUrl = $BaseUrl.TrimEnd("/")
$outputFormat = $outputFormat.Trim().TrimStart(".").ToLowerInvariant()
$outputPrefix = Sanitize-FileNamePart -Value $outputPrefix

try {
    Test-HttpsUrl -Value $BaseUrl -Name "BASE_URL"
}
catch {
    Write-Host $_.Exception.Message -ForegroundColor Yellow
    if ($Interactive) {
        Start-Process notepad.exe $configPath
        return
    }
    throw
}

[int]$maxDownloadMb = 100
if (-not [int]::TryParse($maxDownloadMbText, [ref]$maxDownloadMb) -or $maxDownloadMb -lt 1) {
    Write-Host "Invalid MAX_DOWNLOAD_MB '$maxDownloadMbText'. Use a positive number." -ForegroundColor Yellow
    if ($Interactive) {
        Start-Process notepad.exe $configPath
        return
    }
    throw "Invalid MAX_DOWNLOAD_MB '$maxDownloadMbText'. Use a positive number."
}

[int]$retryCount = 2
if (-not [int]::TryParse($retryCountText, [ref]$retryCount) -or $retryCount -lt 0) {
    Write-Host "Invalid RETRY_COUNT '$retryCountText'. Use 0 or a positive number." -ForegroundColor Yellow
    if ($Interactive) {
        Start-Process notepad.exe $configPath
        return
    }
    throw "Invalid RETRY_COUNT '$retryCountText'. Use 0 or a positive number."
}

[int]$retryDelaySeconds = 3
if (-not [int]::TryParse($retryDelaySecondsText, [ref]$retryDelaySeconds) -or $retryDelaySeconds -lt 0) {
    Write-Host "Invalid RETRY_DELAY_SECONDS '$retryDelaySecondsText'. Use 0 or a positive number." -ForegroundColor Yellow
    if ($Interactive) {
        Start-Process notepad.exe $configPath
        return
    }
    throw "Invalid RETRY_DELAY_SECONDS '$retryDelaySecondsText'. Use 0 or a positive number."
}

$allowedSizes = @("1024x1024", "1536x1024", "1024x1536", "2048x2048", "2048x1152", "3840x2160", "2160x3840")
if ($allowedSizes -notcontains $Size) {
    Write-Host "Invalid SIZE '$Size'. Use one of: $($allowedSizes -join ', ')" -ForegroundColor Yellow
    if ($Interactive) {
        Start-Process notepad.exe $configPath
        return
    }
    throw "Invalid SIZE '$Size'. Use one of: $($allowedSizes -join ', ')"
}

$allowedQualities = @("low", "medium", "high", "auto")
if ($allowedQualities -notcontains $Quality) {
    Write-Host "Invalid QUALITY '$Quality'. Use one of: $($allowedQualities -join ', ')" -ForegroundColor Yellow
    if ($Interactive) {
        Start-Process notepad.exe $configPath
        return
    }
    throw "Invalid QUALITY '$Quality'. Use one of: $($allowedQualities -join ', ')"
}

$allowedFormats = @("png", "jpeg", "webp")
if ($allowedFormats -notcontains $outputFormat) {
    Write-Host "Invalid OUTPUT_FORMAT '$outputFormat'. Use one of: $($allowedFormats -join ', ')" -ForegroundColor Yellow
    if ($Interactive) {
        Start-Process notepad.exe $configPath
        return
    }
    throw "Invalid OUTPUT_FORMAT '$outputFormat'. Use one of: $($allowedFormats -join ', ')"
}

$finalPrompt = $Prompt
if (-not [string]::IsNullOrWhiteSpace($promptPrefix)) {
    $finalPrompt = "$promptPrefix $finalPrompt"
}
if (-not [string]::IsNullOrWhiteSpace($promptSuffix)) {
    $finalPrompt = "$finalPrompt $promptSuffix"
}

if ([string]::IsNullOrWhiteSpace($Out)) {
    $resolvedOutputDir = Expand-OutputPath -PathValue $outputDir
    $safeStamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $fileName = "$outputPrefix-$safeStamp.$outputFormat"
    $Out = Join-Path $resolvedOutputDir $fileName
}
else {
    $Out = Expand-OutputPath -PathValue $Out
}

$outDir = Split-Path -Parent $Out
if (-not [string]::IsNullOrWhiteSpace($outDir) -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir | Out-Null
}

$headers = @{
    "Authorization" = "Bearer $apiKey"
    "Content-Type"  = "application/json; charset=utf-8"
}

$body = @{
    model         = $Model
    prompt        = $finalPrompt
    size          = $Size
    quality       = $Quality
    output_format = $outputFormat
} | ConvertTo-Json -Depth 5

Write-Host ""
Write-Host "Generating image..." -ForegroundColor Cyan
Write-Host "Base URL: $BaseUrl" -ForegroundColor DarkGray
Write-Host "Model: $Model" -ForegroundColor DarkGray
Write-Host "Size: $Size" -ForegroundColor DarkGray
Write-Host "Quality: $Quality" -ForegroundColor DarkGray
Write-Host "User-Agent: $userAgent" -ForegroundColor DarkGray
Write-Host "Disable Keep-Alive: $disableKeepAlive" -ForegroundColor DarkGray
Write-Host "Retries: $retryCount" -ForegroundColor DarkGray
if ($showPrompt) {
    Write-Host "Prompt: $finalPrompt" -ForegroundColor DarkGray
}
else {
    Write-Host "Prompt: hidden by SHOW_PROMPT=false" -ForegroundColor DarkGray
}

$bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($body)

$response = $null
$lastError = $null
$maxAttempts = $retryCount + 1

for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
    if ($maxAttempts -gt 1) {
        Write-Host "Attempt $attempt of $maxAttempts..." -ForegroundColor DarkGray
    }

    try {
        $requestArgs = @{
            Uri        = "$BaseUrl/images/generations"
            Method     = "Post"
            Headers    = $headers
            Body       = $bodyBytes
            UserAgent  = $userAgent
            TimeoutSec = 300
        }

        if ($disableKeepAlive) {
            $requestArgs.DisableKeepAlive = $true
        }

        $response = Invoke-RestMethod @requestArgs
        $lastError = $null
        break
    }
    catch {
        $lastError = $_
        $errorText = $_.ErrorDetails.Message
        if ([string]::IsNullOrWhiteSpace($errorText)) {
            $errorText = $_.Exception.Message
        }

        $isTransient = Test-TransientError -ErrorText $errorText -Exception $_.Exception

        if ($attempt -lt $maxAttempts -and $isTransient) {
            Write-Host "Temporary connection/API error. Retrying in $retryDelaySeconds second(s)..." -ForegroundColor Yellow
            if (-not [string]::IsNullOrWhiteSpace($errorText)) {
                Write-Host $errorText -ForegroundColor DarkGray
            }
            if ($retryDelaySeconds -gt 0) {
                Start-Sleep -Seconds $retryDelaySeconds
            }
            continue
        }

        break
    }
}

if ($lastError) {
    Write-Host ""
    Write-Host "Request failed." -ForegroundColor Red

    $errorText = $lastError.ErrorDetails.Message
    if ([string]::IsNullOrWhiteSpace($errorText)) {
        $errorText = $lastError.Exception.Message
    }

    $handled = $false
    if (-not [string]::IsNullOrWhiteSpace($errorText)) {
        try {
            $errorJson = $errorText | ConvertFrom-Json
            $code = $errorJson.error.code
            $message = $errorJson.error.message

            if ($code -eq "moderation_blocked") {
                Write-Host "The prompt was blocked by the image safety system." -ForegroundColor Yellow
                Write-Host "Try a safer, non-sexual description. For example:" -ForegroundColor Yellow
                Write-Host "A realistic beach vacation portrait of an adult woman in a modest summer dress, sitting on a lounge chair under warm sunlight, natural lifestyle photography, non-suggestive, no nudity, no text, no watermark." -ForegroundColor DarkGray
                $handled = $true
            }
            elseif (-not [string]::IsNullOrWhiteSpace($message)) {
                Write-Host $message
                $handled = $true
            }
        }
        catch {
            # Fall back to plain error text below.
        }
    }

    if (-not $handled -and $errorText -match "underlying connection was closed|unexpected error occurred on a send|Could not create SSL/TLS secure channel") {
        Write-Host "The HTTPS connection failed before the API returned a response." -ForegroundColor Yellow
        Write-Host "Check BASE_URL, network/proxy, system time, and whether the API server certificate is valid." -ForegroundColor Yellow
        Write-Host "This tool now forces TLS 1.2 when running under Windows PowerShell." -ForegroundColor DarkGray
        $handled = $true
    }

    if (-not $handled -and -not [string]::IsNullOrWhiteSpace($errorText)) {
        Write-Host $errorText
    }

    if ($Interactive) {
        return
    }

    exit 1
}

$item = $response.data[0]
$b64 = $item.b64_json
$url = $item.url

if (-not [string]::IsNullOrWhiteSpace($b64)) {
    [IO.File]::WriteAllBytes($Out, [Convert]::FromBase64String($b64))
}
elseif (-not [string]::IsNullOrWhiteSpace($url)) {
    Test-HttpsUrl -Value $url -Name "response image URL"
    Invoke-WebRequest -Uri $url -OutFile $Out -UserAgent $userAgent -TimeoutSec 300

    $maxBytes = [int64]$maxDownloadMb * 1MB
    $downloadedFile = Get-Item -LiteralPath $Out
    if ($downloadedFile.Length -gt $maxBytes) {
        Remove-Item -LiteralPath $Out -Force
        throw "Downloaded image exceeded MAX_DOWNLOAD_MB ($maxDownloadMb MB)."
    }
}
else {
    Write-Host ($response | ConvertTo-Json -Depth 10)
    throw "The response did not contain data[0].b64_json or data[0].url."
}

Write-Host ""
Write-Host "Saved:" -ForegroundColor Green
Write-Host $Out

if ($openAfterSave) {
    Start-Process $Out
}
