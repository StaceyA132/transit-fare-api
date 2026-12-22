<#
.SYNOPSIS
    Start the Oracle + API stack with Docker Compose on Windows (Windows 10/11 or Windows Server with Docker).
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\scripts\setup.ps1
#>
[CmdletBinding()]
param(
    [int]$TimeoutSeconds = 300
)

$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

function Write-Log([string]$Message) { Write-Host "[setup] $Message" }

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    throw 'Docker is not installed. Install Docker Desktop (or Docker Engine on Windows Server) first.'
}
docker compose version | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Docker Compose v2 is required ('docker compose')." }

if (-not (Test-Path .env)) {
    Write-Log 'No .env found, creating one with random passwords.'
    function New-Password { -join ((48..57) + (65..90) + (97..122) | Get-Random -Count 16 | ForEach-Object { [char]$_ }) }
    (Get-Content .env.example) `
        -replace '^ORACLE_PASSWORD=.*', "ORACLE_PASSWORD=Sys$(New-Password)" `
        -replace '^DB_PASSWORD=.*', "DB_PASSWORD=App$(New-Password)" |
        Set-Content .env -Encoding ascii
}

$envValues = @{}
Get-Content .env | Where-Object { $_ -match '^\s*([^#=]+)=(.*)$' } | ForEach-Object {
    $envValues[$Matches[1].Trim()] = $Matches[2].Trim()
}
$port = if ($envValues['APP_PORT']) { $envValues['APP_PORT'] } else { '8080' }

Write-Log 'Building and starting containers (the first Oracle start can take a minute).'
docker compose up -d --build
if ($LASTEXITCODE -ne 0) { throw 'docker compose up failed.' }

Write-Log "Waiting for the API on port $port."
$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
while ((Get-Date) -lt $deadline) {
    try {
        $health = Invoke-RestMethod -Uri "http://localhost:$port/api/health" -TimeoutSec 5
        if ($health.status -eq 'ok') {
            Write-Log "Ready: http://localhost:$port"
            exit 0
        }
    } catch {
        Start-Sleep -Seconds 5
    }
}

docker compose logs --tail 40 api
throw "The API did not become healthy within $TimeoutSeconds seconds."
