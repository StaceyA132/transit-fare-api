<#
.SYNOPSIS
    Back up the app schema with Oracle Data Pump (expdp) and keep the newest N backups.
.DESCRIPTION
    Same steps as backup.sh, for Windows. Schedule it with Task Scheduler for nightly backups:
    schtasks /Create /SC DAILY /ST 02:00 /TN "FareBackup" /TR "powershell -File C:\path\to\scripts\backup.ps1"
.EXAMPLE
    .\scripts\backup.ps1 -Keep 14
#>
[CmdletBinding()]
param(
    [int]$Keep = 7
)

$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

function Write-Log([string]$Message) { Write-Host "[backup] $Message" }
function Invoke-Checked {
    param([scriptblock]$Command, [string]$What)
    & $Command
    if ($LASTEXITCODE -ne 0) { throw "$What failed (exit code $LASTEXITCODE)." }
}

$envValues = @{}
Get-Content .env | Where-Object { $_ -match '^\s*([^#=]+)=(.*)$' } | ForEach-Object {
    $envValues[$Matches[1].Trim()] = $Matches[2].Trim()
}
$sysPassword = $envValues['ORACLE_PASSWORD']
$schema = if ($envValues['DB_USER']) { $envValues['DB_USER'] } else { 'fares' }

$backupDir = 'backups'
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd_HHmmss')
$dump = "fares_$stamp.dmp"
$logFile = "fares_$stamp.log"
$containerDir = '/opt/oracle/oradata/backups'

New-Item -ItemType Directory -Force -Path $backupDir | Out-Null

Write-Log 'Preparing Data Pump directory inside the database container.'
Invoke-Checked { docker compose exec -T db mkdir -p $containerDir } 'mkdir'
$sql = "WHENEVER SQLERROR EXIT FAILURE`nCREATE OR REPLACE DIRECTORY fare_backup_dir AS '$containerDir';`nEXIT`n"
Invoke-Checked { $sql | docker compose exec -T db sqlplus -s "system/$sysPassword@FREEPDB1" } 'CREATE DIRECTORY'

Write-Log "Exporting schema $schema to $dump."
Invoke-Checked {
    docker compose exec -T db expdp "system/$sysPassword@FREEPDB1" "schemas=$schema" `
        directory=fare_backup_dir "dumpfile=$dump" "logfile=$logFile" | Out-Null
} 'expdp'

Invoke-Checked { docker compose cp "db:$containerDir/$dump" (Join-Path $backupDir $dump) } 'copy dump'
Invoke-Checked { docker compose cp "db:$containerDir/$logFile" (Join-Path $backupDir $logFile) } 'copy log'
docker compose exec -T db rm -f "$containerDir/$dump" "$containerDir/$logFile" | Out-Null

$zip = Join-Path $backupDir "fares_$stamp.zip"
Compress-Archive -Path (Join-Path $backupDir $dump) -DestinationPath $zip -Force
Remove-Item (Join-Path $backupDir $dump)
Write-Log ("Saved {0} ({1:N1} KB)." -f $zip, ((Get-Item $zip).Length / 1KB))

# Retention: keep only the newest $Keep backups.
Get-ChildItem $backupDir -Filter 'fares_*.zip' |
    Sort-Object LastWriteTime -Descending |
    Select-Object -Skip $Keep |
    ForEach-Object {
        Remove-Item $_.FullName
        Remove-Item ($_.FullName -replace '\.zip$', '.log') -ErrorAction SilentlyContinue
        Write-Log "Removed old backup $($_.Name)."
    }
