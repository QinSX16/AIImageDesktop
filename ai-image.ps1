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

function Get-RequestErrorInfo {
    param(
        [string]$ErrorText,
        [object]$Exception
    )

    $statusCode = $null
    $statusDescription = $null
    if ($Exception -and $Exception.Response) {
        try {
            $statusCode = [int]$Exception.Response.StatusCode
            $statusDescription = $Exception.Response.StatusDescription
        }
        catch {
        }
    }

    $code = $null
    $message = $null
    $type = $null

    if (-not [string]::IsNullOrWhiteSpace($ErrorText)) {
        try {
            $errorJson = $ErrorText | ConvertFrom-Json
            if ($errorJson.error) {
                $code = $errorJson.error.code
                $message = $errorJson.error.message
                $type = $errorJson.error.type
            }
            else {
                $code = $errorJson.code
                $message = $errorJson.message
                $type = $errorJson.type
            }
        }
        catch {
            $message = $ErrorText
        }
    }

    if ([string]::IsNullOrWhiteSpace($message) -and $Exception) {
        $message = $Exception.Message
    }

    [pscustomobject]@{
        StatusCode        = $statusCode
        StatusDescription = $statusDescription
        Code              = $code
        Type              = $type
        Message           = $message
        Raw               = $ErrorText
    }
}

function Write-FriendlyRequestError {
    param(
        [object]$Info,
        [string]$BaseUrl,
        [string]$Model,
        [string]$Size,
        [string]$Quality
    )

    $text = "$($Info.Code) $($Info.Type) $($Info.Message)"
    $statusCode = $Info.StatusCode

    if ($statusCode) {
        Write-Host "HTTP status: $statusCode $($Info.StatusDescription)" -ForegroundColor DarkGray
    }
    if (-not [string]::IsNullOrWhiteSpace($Info.Code)) {
        Write-Host "Error code: $($Info.Code)" -ForegroundColor DarkGray
    }

    if ($Info.Code -eq "moderation_blocked" -or $text -match "safety|moderation|policy|sexual") {
        Write-Host "Cause: the prompt was blocked by the image safety system." -ForegroundColor Yellow
        Write-Host "Try: use a non-sexual, non-violent, policy-safe description. Avoid nudity, minors, gore, and suggestive wording." -ForegroundColor Yellow
        Write-Host "Example: A realistic beach vacation portrait of an adult woman in a modest summer dress, natural lifestyle photography, non-suggestive, no nudity, no text, no watermark." -ForegroundColor DarkGray
        return $true
    }

    if ($statusCode -eq 401 -or $Info.Code -match "invalid_api_key|unauthorized|authentication" -or $text -match "api key|apikey|unauthorized|authentication") {
        Write-Host "Cause: API_KEY is missing, invalid, expired, or rejected by the provider." -ForegroundColor Yellow
        Write-Host "Try: open the config file and check API_KEY. Remove extra spaces, quotes, or line breaks." -ForegroundColor Yellow
        return $true
    }

    if ($statusCode -eq 403 -or $text -match "forbidden|permission|not allowed|access denied|account|billing|quota|balance|insufficient") {
        Write-Host "Cause: the account/key lacks permission, balance, quota, or image generation access." -ForegroundColor Yellow
        Write-Host "Try: check provider balance, group permissions, image generation switch, and whether this key belongs to the right group." -ForegroundColor Yellow
        return $true
    }

    if ($statusCode -eq 404 -or $text -match "not found|no such endpoint|unknown url|unsupported endpoint") {
        Write-Host "Cause: BASE_URL or endpoint does not support image generation." -ForegroundColor Yellow
        Write-Host "Request URL: $BaseUrl/images/generations" -ForegroundColor DarkGray
        Write-Host "Try: make sure BASE_URL is the provider's /v1 address and that /v1/images/generations is supported." -ForegroundColor Yellow
        return $true
    }

    if ($text -match "model.*not.*found|model_not_found|unknown model|invalid model|does not exist") {
        Write-Host "Cause: the model name is unavailable or this key has no access to it." -ForegroundColor Yellow
        Write-Host "Current model: $Model" -ForegroundColor DarkGray
        Write-Host "Try: confirm the exact model ID in the provider dashboard, for example gpt-image-2." -ForegroundColor Yellow
        return $true
    }

    if ($statusCode -eq 400 -or $Info.Code -match "invalid_request|invalid_value|bad_request" -or $text -match "invalid|unsupported|bad request") {
        Write-Host "Cause: one or more request parameters are not accepted." -ForegroundColor Yellow
        Write-Host "Current parameters: model=$Model, size=$Size, quality=$Quality" -ForegroundColor DarkGray
        Write-Host "Try: use SIZE=1024x1024 and QUALITY=medium first, then check whether the model supports your parameters." -ForegroundColor Yellow
        return $true
    }

    if ($statusCode -eq 408 -or $text -match "timed out|timeout|operation has timed out") {
        Write-Host "Cause: request timed out, often due to complex prompts, large size, or high quality." -ForegroundColor Yellow
        Write-Host "Try: lower to SIZE=1024x1024 and QUALITY=medium, or increase RETRY_COUNT." -ForegroundColor Yellow
        return $true
    }

    if ($statusCode -eq 429 -or $text -match "rate limit|too many requests|quota|insufficient_quota") {
        Write-Host "Cause: rate limit, quota exhaustion, or provider throttling." -ForegroundColor Yellow
        Write-Host "Try: wait and retry, check balance/quota, and reduce request frequency." -ForegroundColor Yellow
        return $true
    }

    if ($statusCode -ge 500 -and $statusCode -le 599) {
        Write-Host "Cause: provider or upstream API temporary failure." -ForegroundColor Yellow
        Write-Host "Try: retry later, check provider status, or switch BASE_URL." -ForegroundColor Yellow
        return $true
    }

    if ($text -match "underlying connection was closed|unexpected error occurred on a send|Could not create SSL/TLS secure channel") {
        Write-Host "Cause: HTTPS/TLS connection was interrupted before the API returned a response." -ForegroundColor Yellow
        Write-Host "Try: check network/proxy/system time/certificates. For complex images, lower size/quality. TLS 1.2, Disable Keep-Alive, and retries are enabled by default." -ForegroundColor Yellow
        return $true
    }

    if ($text -match "could not resolve|no such host|name resolution|dns") {
        Write-Host "Cause: DNS lookup failed. The API host could not be resolved." -ForegroundColor Yellow
        Write-Host "Try: check BASE_URL, DNS, network, and proxy settings." -ForegroundColor Yellow
        return $true
    }

    if ($text -match "connection refused|actively refused") {
        Write-Host "Cause: the server refused the connection." -ForegroundColor Yellow
        Write-Host "Try: confirm BASE_URL is a reachable https://.../v1 address." -ForegroundColor Yellow
        return $true
    }

    if ($text -match "certificate|cert|trust|ssl") {
        Write-Host "Cause: HTTPS certificate validation failed." -ForegroundColor Yellow
        Write-Host "Try: check system time, certificate trust, or use the provider's official domain." -ForegroundColor Yellow
        return $true
    }

    if (-not [string]::IsNullOrWhiteSpace($Info.Message)) {
        Write-Host "API response:" -ForegroundColor Yellow
        Write-Host $Info.Message
        return $true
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

    $errorInfo = Get-RequestErrorInfo -ErrorText $errorText -Exception $lastError.Exception
    $handled = Write-FriendlyRequestError -Info $errorInfo -BaseUrl $BaseUrl -Model $Model -Size $Size -Quality $Quality

    if (-not $handled -and -not [string]::IsNullOrWhiteSpace($errorText)) {
        Write-Host $errorText
    }

    if ($Interactive) {
        return
    }

    exit 1
}

if (-not $response -or -not $response.data -or $response.data.Count -lt 1) {
    Write-Host ""
    Write-Host "Request succeeded, but the response did not contain image data." -ForegroundColor Red
    Write-Host "Cause: the provider returned a non-compatible response or no image data." -ForegroundColor Yellow
    Write-Host "Try: confirm the provider supports /v1/images/generations, then send the response below to the provider." -ForegroundColor Yellow
    Write-Host ($response | ConvertTo-Json -Depth 10)
    if ($Interactive) {
        return
    }
    exit 1
}

$item = $response.data[0]
$b64 = $item.b64_json
$url = $item.url

try {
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
        Write-Host ""
        Write-Host "Request succeeded, but no image payload was found." -ForegroundColor Red
        Write-Host "Cause: the response does not contain data[0].b64_json or data[0].url." -ForegroundColor Yellow
        Write-Host "Try: confirm the provider returns an OpenAI-compatible Images API response." -ForegroundColor Yellow
        Write-Host ($response | ConvertTo-Json -Depth 10)
        if ($Interactive) {
            return
        }
        exit 1
    }
}
catch {
    Write-Host ""
    Write-Host "Image save failed." -ForegroundColor Red
    Write-Host "Cause: the image was generated, but saving or downloading it locally failed." -ForegroundColor Yellow
    Write-Host "Output path: $Out" -ForegroundColor DarkGray
    Write-Host "Try: check OUTPUT_DIR permissions, disk space, or switch the output directory to Desktop." -ForegroundColor Yellow
    Write-Host $_.Exception.Message
    if ($Interactive) {
        return
    }
    exit 1
}

Write-Host ""
Write-Host "Saved:" -ForegroundColor Green
Write-Host $Out

if ($openAfterSave) {
    Start-Process $Out
}
