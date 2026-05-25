$ErrorActionPreference = "Continue"

try {
    [Console]::InputEncoding = [System.Text.Encoding]::UTF8
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
}
catch {
}

Set-Location $PSScriptRoot

$generator = Join-Path $PSScriptRoot "duckcu-image.ps1"

if (-not (Test-Path $generator)) {
    Write-Host "duckcu-image.ps1 was not found." -ForegroundColor Red
    Read-Host "Press Enter to close"
    exit 1
}

do {
    try {
        & $generator -Interactive
    }
    catch {
        Write-Host ""
        Write-Host "Unexpected error:" -ForegroundColor Red
        Write-Host $_.Exception.Message
    }

    Write-Host ""
    $again = Read-Host "Generate another image? Type Y and press Enter, or just press Enter to close"
}
while ($again -match "^[Yy]([Ee][Ss])?$")

Write-Host ""
Write-Host "Window will close in 2 seconds."
Start-Sleep -Seconds 2
