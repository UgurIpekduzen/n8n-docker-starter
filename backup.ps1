$ErrorActionPreference = "Stop"

New-Item -ItemType Directory -Force -Path (Join-Path $PSScriptRoot "backups") | Out-Null

$ErrorActionPreference = "SilentlyContinue"
$null = docker volume inspect n8n-docker_n8n_data 2>&1
$volumeExists = ($LASTEXITCODE -eq 0)
$ErrorActionPreference = "Stop"

if ($volumeExists) {
    $ts = Get-Date -Format 'yyyyMMdd-HHmmss'
    $absPath = (Resolve-Path (Join-Path $PSScriptRoot "backups")).Path.Replace('\', '/')
    docker run --rm -v n8n-docker_n8n_data:/data -v "${absPath}:/backup" alpine:3 tar czf "/backup/n8n-backup-$ts.tar.gz" -C /data .
    Write-Host "Backup saved: backups\n8n-backup-$ts.tar.gz"
    Get-ChildItem (Join-Path $PSScriptRoot "backups") -Filter 'n8n-backup-*.tar.gz' |
        Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-7) } |
        Remove-Item -Force
} else {
    Write-Host "No data volume found, skipping backup."
}
