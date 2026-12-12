# PowerShell equivalent of env.sh.
# Run from the repository root:
#   .\env.ps1
# If execution policy blocks it:
#   powershell -ExecutionPolicy Bypass -File .\env.ps1

$ErrorActionPreference = "Stop"

function Get-RandomHex {
    param([int]$Length)

    $bytes = New-Object byte[] $Length
    [void][System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    return -join ($bytes | ForEach-Object { $_.ToString("x2") })
}

function Get-DbEncryptionKey {
    $bytes = New-Object byte[] 32
    [void][System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    return [Convert]::ToBase64String($bytes).Replace('+', '-').Replace('/', '_')
}

function Set-DotenvValue {
    param(
        [string]$Path,
        [string]$Key,
        [string]$Value
    )

    $text = Get-Content -Path $Path -Raw
    $pattern = "(?m)^" + [regex]::Escape($Key) + "=.*$"
    $replacement = "$Key=$Value"
    $text = [regex]::Replace($text, $pattern, { param($match) $replacement })
    Set-Content -Path $Path -Value $text -NoNewline
}

function Read-YesNo {
    param(
        [string]$Prompt,
        [string]$Default = "n"
    )

    while ($true) {
        $answer = Read-Host $Prompt
        if ([string]::IsNullOrWhiteSpace($answer)) {
            $answer = $Default
        }

        if ($answer -match '^[Yy]') { return $true }
        if ($answer -match '^[Nn]') { return $false }

        Write-Host "Please answer y or n." -ForegroundColor Red
    }
}

if (-not (Test-Path .env.example)) {
    Write-Host "No .env.example found in the current directory: $(Get-Location)" -ForegroundColor Red
    exit 1
}

if (Test-Path .env) {
    if (-not (Read-YesNo -Prompt "A .env file already exists. Do you want to overwrite it? (y/n)" -Default "n")) {
        Write-Host "Exiting..." -ForegroundColor Yellow
        exit 0
    }
}

Write-Host "Generating secrets..." -ForegroundColor Yellow

$serviceKey = Get-RandomHex -Length 32
$signingSecret = Get-RandomHex -Length 32
$userAuthSecret = Get-RandomHex -Length 32
$tunnelServerKey = Get-RandomHex -Length 32
$dbEncryptionKey = Get-DbEncryptionKey

Copy-Item .env.example .env -Force
$envFile = Join-Path (Get-Location) ".env"

Set-DotenvValue -Path $envFile -Key "TRACECAT__DB_ENCRYPTION_KEY" -Value $dbEncryptionKey
Set-DotenvValue -Path $envFile -Key "TRACECAT__SERVICE_KEY" -Value $serviceKey
Set-DotenvValue -Path $envFile -Key "TRACECAT__SIGNING_SECRET" -Value $signingSecret
Set-DotenvValue -Path $envFile -Key "USER_AUTH_SECRET" -Value $userAuthSecret
Set-DotenvValue -Path $envFile -Key "TRACECAT__TUNNEL_SERVER_KEY" -Value $tunnelServerKey

$envMode = if (Read-YesNo -Prompt "Use production mode? (y/n, default: y)" -Default "y") {
    "production"
} else {
    "development"
}

Set-DotenvValue -Path $envFile -Key "TRACECAT__APP_ENV" -Value $envMode
Set-DotenvValue -Path $envFile -Key "NODE_ENV" -Value $envMode
Set-DotenvValue -Path $envFile -Key "NEXT_PUBLIC_APP_ENV" -Value $envMode

while ($true) {
    $rawAppUrl = Read-Host "Set PUBLIC_APP_URL environment variable to (default: localhost)"
    $cleanAppUrl = ($rawAppUrl -replace '^\s*https?://', '').Trim()

    if ([string]::IsNullOrWhiteSpace($cleanAppUrl)) {
        $cleanAppUrl = "localhost"
    }

    if ($cleanAppUrl -eq "0.0.0.0") {
        Write-Host "Cannot use 0.0.0.0 as address." -ForegroundColor Red
        continue
    }

    if ($cleanAppUrl -match '^([^:]+)(?::(\d+))?$') {
        $hostname = $matches[1]
        $appPort = $matches[2]
    } else {
        $hostname = $cleanAppUrl
        $appPort = $null
    }

    break
}

if ($appPort) {
    $publicAppUrl = "http://${hostname}:${appPort}"
} else {
    $publicAppUrl = "http://${hostname}"
}

$publicAppUrl = $publicAppUrl.TrimEnd('/')
$publicApiUrl = "$publicAppUrl/api"

Set-DotenvValue -Path $envFile -Key "PUBLIC_APP_URL" -Value $publicAppUrl
Set-DotenvValue -Path $envFile -Key "PUBLIC_API_URL" -Value $publicApiUrl
if ($appPort) {
    Set-DotenvValue -Path $envFile -Key "PUBLIC_APP_PORT" -Value $appPort
}

$sslMode = if (Read-YesNo -Prompt "Require PostgreSQL SSL mode? (y/n, default: n)" -Default "n") {
    "require"
} else {
    "disable"
}
Set-DotenvValue -Path $envFile -Key "TRACECAT__DB_SSLMODE" -Value $sslMode

while ($true) {
    $superadminEmail = Read-Host "Enter email address for the first user (superadmin)"
    if ($superadminEmail -match '^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$') {
        break
    }
    Write-Host "Please enter a valid email address." -ForegroundColor Red
}
Set-DotenvValue -Path $envFile -Key "TRACECAT__AUTH_SUPERADMIN_EMAIL" -Value $superadminEmail

$allowedOrigins = @("http://localhost:3000", $publicAppUrl) | Select-Object -Unique
Set-DotenvValue -Path $envFile -Key "TRACECAT__ALLOW_ORIGINS" -Value ($allowedOrigins -join ',')

Write-Host "Environment file created successfully: $envFile" -ForegroundColor Green
Write-Host "First user (superadmin) email set to: $superadminEmail" -ForegroundColor Green
