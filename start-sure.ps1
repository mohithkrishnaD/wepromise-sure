param(
    [switch]$Rebuild,
    [switch]$WithLocalAI
)

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

Write-Host "=== Sure Local Personal Finance Launcher ===" -ForegroundColor Cyan

# 1. Ensure .env exists (only create on first run; never overwrite existing SECRET_KEY_BASE)
if (-not (Test-Path ".env")) {
    if (-not (Test-Path ".env.local.airgapped.example")) {
        Write-Error "Missing .env.local.airgapped.example in $PSScriptRoot"
        exit 1
    }
    Write-Host "Creating .env from .env.local.airgapped.example with a fresh SECRET_KEY_BASE..." -ForegroundColor Yellow
    $bytes = New-Object byte[] 64
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $secret = ($bytes | ForEach-Object { $_.ToString("x2") }) -join ""
    (Get-Content ".env.local.airgapped.example") -replace '^SECRET_KEY_BASE=.*$', "SECRET_KEY_BASE=$secret" | Set-Content ".env"
}

# Read PORT from .env if set (default 3000)
$port = "3000"
$portLine = Get-Content ".env" | Where-Object { $_ -match '^\s*PORT\s*=\s*(\d+)' } | Select-Object -First 1
if ($portLine -match '^\s*PORT\s*=\s*(\d+)') {
    $port = $Matches[1]
}

# 2. Ensure Docker Desktop is running
$dockerOk = $false
try {
    docker info *> $null
    if ($LASTEXITCODE -eq 0) { $dockerOk = $true }
} catch {}

if (-not $dockerOk) {
    $dockerExe = "C:\Program Files\Docker\Docker\Docker Desktop.exe"
    if (Test-Path $dockerExe) {
        Write-Host "Starting Docker Desktop..." -ForegroundColor Yellow
        Start-Process $dockerExe
        $deadline = (Get-Date).AddSeconds(90)
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 3
            try {
                docker info *> $null
                if ($LASTEXITCODE -eq 0) {
                    $dockerOk = $true
                    break
                }
            } catch {}
            Write-Host "." -NoNewline
        }
        Write-Host ""
    }
}

if (-not $dockerOk) {
    Write-Error "Docker Desktop is not running. Please open Docker Desktop, wait until it says 'Engine running', and try again."
    exit 1
}

# 3. Start containers
$composeArgs = @("compose", "-f", "compose.local.yml")
if ($WithLocalAI) {
    $composeArgs += @("--profile", "local-ai")
}
$composeArgs += @("up", "-d")
if ($Rebuild) {
    $composeArgs += "--build"
}

Write-Host "Starting local containers..." -ForegroundColor Cyan
& docker @composeArgs
if ($LASTEXITCODE -ne 0) {
    Write-Error "docker compose failed. Check Docker Desktop logs."
    exit 1
}

# 4. Wait for Rails /up healthcheck
$localUrl = "http://localhost:$port"
$healthUrl = "$localUrl/up"
Write-Host "Waiting for Sure to become ready at $localUrl ..." -ForegroundColor Cyan

$ready = $false
$deadline = (Get-Date).AddSeconds(120)
while ((Get-Date) -lt $deadline) {
    try {
        $resp = Invoke-WebRequest -Uri $healthUrl -UseBasicParsing -TimeoutSec 3
        if ($resp.StatusCode -eq 200) {
            $ready = $true
            break
        }
    } catch {}
    Start-Sleep -Seconds 2
}

# 5. Show LAN URLs for phone access
Write-Host ""
if ($ready) {
    Write-Host "Sure is running!" -ForegroundColor Green
} else {
    Write-Host "Server is still initializing (first boot runs DB migrations). Check: docker compose -f compose.local.yml logs -f web" -ForegroundColor Yellow
}

Write-Host "  Laptop URL : $localUrl" -ForegroundColor White
$lanIps = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object {
        $_.IPAddress -notmatch '^(127\.|169\.254\.)' -and
        $_.InterfaceAlias -notmatch 'vEthernet|WSL|Docker|Loopback'
    } |
    Select-Object -ExpandProperty IPAddress -Unique

if ($lanIps) {
    foreach ($ip in $lanIps) {
        Write-Host "  Phone URL  : http://${ip}:$port" -ForegroundColor Cyan
    }
}

# 6. Open in standalone Windows app mode (Edge or Chrome), or default browser
$edgePaths = @(
    "$env:ProgramFiles (x86)\Microsoft\Edge\Application\msedge.exe",
    "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
)
$chromePaths = @(
    "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
    "$env:ProgramFiles (x86)\Google\Chrome\Application\chrome.exe",
    "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
)

$appBrowser = ($edgePaths + $chromePaths) | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($appBrowser) {
    Start-Process -FilePath $appBrowser -ArgumentList "--app=$localUrl"
} else {
    Start-Process $localUrl
}
