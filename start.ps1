$ErrorActionPreference = "Stop"

$EnvFile = Join-Path $PSScriptRoot ".env"

# Load .env
$EnvVars = @{}
if (Test-Path $EnvFile) {
    Get-Content $EnvFile | Where-Object { $_ -match "^[^#].+=.+" } | ForEach-Object {
        $parts = $_ -split "=", 2
        $EnvVars[$parts[0].Trim()] = $parts[1].Trim()
    }
}

# ngrok token
if (-not $EnvVars["NGROK_AUTHTOKEN"]) {
    $token = Read-Host "ngrok Auth Token (leave empty for local-only)"
    if ($token) { $EnvVars["NGROK_AUTHTOKEN"] = $token }
}

# ngrok basic auth (only when ngrok is used, only if not already in .env)
$EnvFileContent = if (Test-Path $EnvFile) { Get-Content $EnvFile } else { @() }
if ($EnvVars["NGROK_AUTHTOKEN"] -and -not ($EnvFileContent -match "^NGROK_BASIC_AUTH_PASSWORD=")) {
    $pass = Read-Host "ngrok Basic Auth password (leave empty to skip)"
    $EnvVars["NGROK_BASIC_AUTH_PASSWORD"] = $pass
}

# n8n admin credentials
if (-not $EnvVars["N8N_ADMIN_EMAIL"]) {
    $EnvVars["N8N_ADMIN_EMAIL"] = Read-Host "n8n Admin Email"
}
if (-not $EnvVars["N8N_ADMIN_PASSWORD"]) {
    $EnvVars["N8N_ADMIN_PASSWORD"] = Read-Host "n8n Admin Password" -AsSecureString | ForEach-Object { [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($_)) }
}

# Encryption key (only if not already in .env)
if (-not ($EnvFileContent -match "^N8N_ENCRYPTION_KEY=")) {
    $key = Read-Host "N8N Encryption Key (leave empty to skip)"
    $EnvVars["N8N_ENCRYPTION_KEY"] = $key
}

# Timezone selection
if (-not $EnvVars["TIMEZONE"]) {
    $TimezoneList = @(
        "Europe/Istanbul",
        "Europe/London",
        "Europe/Berlin",
        "Europe/Paris",
        "America/New_York",
        "America/Chicago",
        "America/Los_Angeles",
        "Asia/Tokyo",
        "Asia/Shanghai",
        "Asia/Kolkata",
        "UTC",
        "Enter manually"
    )
    Write-Host ""
    Write-Host "Select timezone:"
    for ($i = 0; $i -lt $TimezoneList.Count; $i++) {
        Write-Host ("  {0,2}) {1}" -f ($i + 1), $TimezoneList[$i])
    }
    Write-Host ""
    while ($true) {
        $TzSel = Read-Host "Choice [1-$($TimezoneList.Count)]"
        if ($TzSel -match '^\d+$') {
            $TzIdx = [int]$TzSel - 1
            if ($TzIdx -ge 0 -and $TzIdx -lt $TimezoneList.Count) {
                if ($TimezoneList[$TzIdx] -eq "Enter manually") {
                    do { $EnvVars["TIMEZONE"] = Read-Host "Timezone (e.g. Europe/Istanbul)" }
                    while (-not $EnvVars["TIMEZONE"])
                } else {
                    $EnvVars["TIMEZONE"] = $TimezoneList[$TzIdx]
                }
                break
            }
        }
        Write-Host "Invalid choice, enter a number between 1-$($TimezoneList.Count)."
    }
}

# Update .env
function Update-Env($key, $val) {
    if (Test-Path $EnvFile) {
        $content = Get-Content $EnvFile
        if ($content -match "^${key}=") {
            $content = $content -replace "^${key}=.*", "${key}=${val}"
            Set-Content $EnvFile $content
        } else {
            Add-Content $EnvFile "${key}=${val}"
        }
    } else {
        Set-Content $EnvFile "${key}=${val}"
    }
}

if ($EnvVars["NGROK_AUTHTOKEN"]) { Update-Env "NGROK_AUTHTOKEN" $EnvVars["NGROK_AUTHTOKEN"] }
Update-Env "NGROK_BASIC_AUTH_PASSWORD" $EnvVars["NGROK_BASIC_AUTH_PASSWORD"]
if ($EnvVars["N8N_ADMIN_EMAIL"])    { Update-Env "N8N_ADMIN_EMAIL"    $EnvVars["N8N_ADMIN_EMAIL"] }
if ($EnvVars["N8N_ADMIN_PASSWORD"]) { Update-Env "N8N_ADMIN_PASSWORD" $EnvVars["N8N_ADMIN_PASSWORD"] }
Update-Env "N8N_ENCRYPTION_KEY" $EnvVars["N8N_ENCRYPTION_KEY"]
Update-Env "TIMEZONE" $EnvVars["TIMEZONE"]

# Ensure backups directory exists for the backup container volume mount
New-Item -ItemType Directory -Force -Path (Join-Path $PSScriptRoot "backups") | Out-Null

# Determine step count
$UseNgrok = [bool]$EnvVars["NGROK_AUTHTOKEN"]
$Total = if ($UseNgrok) { 4 } else { 2 }
$Step = 0

# Stop existing containers before rebuild
docker compose down --remove-orphans 2>$null

# Build
$Step++
Write-Host "[$Step/$Total] Building image..."
docker compose build
if ($LASTEXITCODE -ne 0) { Write-Error "Build failed."; exit 1 }

if ($UseNgrok) {
    # Start ngrok
    $Step++
    Write-Host "[$Step/$Total] Starting ngrok..."
    docker compose up -d ngrok

    # Wait for ngrok tunnel
    $Step++
    Write-Host "[$Step/$Total] Waiting for ngrok tunnel..."
    $WebhookUrl = $null
    for ($i = 0; $i -lt 30; $i++) {
        try {
            $Response = Invoke-RestMethod -Uri "http://localhost:4040/api/tunnels" -ErrorAction Stop
            if ($Response.tunnels.Count -gt 0) {
                $WebhookUrl = $Response.tunnels[0].public_url
                break
            }
        } catch {}
        Start-Sleep -Seconds 1
    }

    if (-not $WebhookUrl) {
        Write-Error "ERROR: ngrok tunnel could not be established within 30 seconds."
        exit 1
    }
    Write-Host "      URL: $WebhookUrl"
    Update-Env "WEBHOOK_URL" $WebhookUrl
}

# Auto-restore latest backup if data volume does not exist
$ErrorActionPreference = "SilentlyContinue"
$null = docker volume inspect n8n-docker_n8n_data 2>&1
$volumeMissing = ($LASTEXITCODE -ne 0)
$ErrorActionPreference = "Stop"
if ($volumeMissing) {
    $latestBackup = Get-ChildItem (Join-Path $PSScriptRoot "backups") -Filter "n8n-backup-*.tar.gz" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1
    if ($latestBackup) {
        Write-Host "Restoring latest backup: $($latestBackup.Name)..."
        $absPath = (Resolve-Path (Join-Path $PSScriptRoot "backups")).Path.Replace('\', '/')
        $ErrorActionPreference = "SilentlyContinue"
        $null = docker compose create n8n 2>&1
        $ErrorActionPreference = "Stop"
        docker run --rm -v n8n-docker_n8n_data:/data -v "${absPath}:/backup" alpine:3 sh -c "cd /data && tar xzf /backup/$($latestBackup.Name)"
        Write-Host "Restore complete."
    }
}

# Start n8n and backup
$Step++
Write-Host "[$Step/$Total] Starting n8n..."
docker compose up -d n8n backup

# Wait for n8n and auto-complete owner setup on first run
for ($i = 0; $i -lt 60; $i++) {
    try {
        $health = Invoke-RestMethod -Uri "http://localhost:5678/healthz" -ErrorAction Stop
        if ($health.status -eq "ok") { break }
    } catch {}
    Start-Sleep -Seconds 1
}

try {
    $body = @{
        email     = $EnvVars["N8N_ADMIN_EMAIL"]
        firstName = "Admin"
        lastName  = "User"
        password  = $EnvVars["N8N_ADMIN_PASSWORD"]
    } | ConvertTo-Json
    Invoke-RestMethod -Uri "http://localhost:5678/rest/owner/setup" -Method Post -Body $body -ContentType "application/json" -ErrorAction Stop | Out-Null
} catch {}

Write-Host ""
Write-Host "Ready!"
Write-Host "  n8n  -> http://localhost:5678"
if ($UseNgrok) {
    Write-Host "  ngrok      -> http://localhost:4040"
    Write-Host "  Public URL -> $WebhookUrl"
}
