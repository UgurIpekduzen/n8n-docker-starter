#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"

# Load .env
if [ -f "$ENV_FILE" ]; then
  while IFS='=' read -r key value || [ -n "$key" ]; do
    [[ -z "$key" || "$key" == \#* ]] && continue
    export "$key=$value"
  done < "$ENV_FILE"
fi

# Update .env (defined early so prompts can use it)
update_env() {
  local key="$1" val="$2"
  if grep -q "^${key}=" "$ENV_FILE" 2>/dev/null; then
    sed -i "s|^${key}=.*|${key}=${val}|" "$ENV_FILE"
  else
    echo "${key}=${val}" >> "$ENV_FILE"
  fi
}

# ngrok token (only prompt on first run when key is absent from .env)
if ! grep -q "^NGROK_AUTHTOKEN=" "$ENV_FILE" 2>/dev/null; then
  read -rp "ngrok Auth Token (leave empty for local-only): " NGROK_AUTHTOKEN
  update_env "NGROK_AUTHTOKEN" "$NGROK_AUTHTOKEN"
fi

# ngrok basic auth (only when ngrok is used, only if not already in .env)
if [ -n "$NGROK_AUTHTOKEN" ] && ! grep -q "^NGROK_BASIC_AUTH_PASSWORD=" "$ENV_FILE" 2>/dev/null; then
  read -rp "ngrok Basic Auth password (leave empty to skip): " NGROK_BASIC_AUTH_PASSWORD
  update_env "NGROK_BASIC_AUTH_PASSWORD" "$NGROK_BASIC_AUTH_PASSWORD"
fi

# n8n admin credentials
if [ -z "$N8N_ADMIN_EMAIL" ]; then
  read -rp "n8n Admin Email: " N8N_ADMIN_EMAIL
fi
if [ -z "$N8N_ADMIN_PASSWORD" ]; then
  read -rsp "n8n Admin Password: " N8N_ADMIN_PASSWORD
  echo ""
fi

# Encryption key (only if not already in .env)
if ! grep -q "^N8N_ENCRYPTION_KEY=" "$ENV_FILE" 2>/dev/null; then
  read -rp "N8N Encryption Key (leave empty to skip): " N8N_ENCRYPTION_KEY
  update_env "N8N_ENCRYPTION_KEY" "$N8N_ENCRYPTION_KEY"
fi

# Timezone selection
if [ -z "$TIMEZONE" ]; then
  TIMEZONE_LIST=(
    "Europe/Istanbul"
    "Europe/London"
    "Europe/Berlin"
    "Europe/Paris"
    "America/New_York"
    "America/Chicago"
    "America/Los_Angeles"
    "Asia/Tokyo"
    "Asia/Shanghai"
    "Asia/Kolkata"
    "UTC"
    "Enter manually"
  )
  echo ""
  echo "Select timezone:"
  for i in "${!TIMEZONE_LIST[@]}"; do
    printf "  %2d) %s\n" $((i+1)) "${TIMEZONE_LIST[$i]}"
  done
  echo ""
  while true; do
    read -rp "Choice [1-${#TIMEZONE_LIST[@]}]: " TZ_SEL
    if [[ "$TZ_SEL" =~ ^[0-9]+$ ]] && [ "$TZ_SEL" -ge 1 ] && [ "$TZ_SEL" -le "${#TIMEZONE_LIST[@]}" ]; then
      SELECTED="${TIMEZONE_LIST[$((TZ_SEL-1))]}"
      if [ "$SELECTED" = "Enter manually" ]; then
        while [ -z "$TIMEZONE" ]; do
          read -rp "Timezone (e.g. Europe/Istanbul): " TIMEZONE
        done
      else
        TIMEZONE="$SELECTED"
      fi
      break
    fi
    echo "Invalid choice, enter a number between 1-${#TIMEZONE_LIST[@]}."
  done
fi

[ -n "$N8N_ADMIN_EMAIL" ]    && update_env "N8N_ADMIN_EMAIL"    "$N8N_ADMIN_EMAIL"
[ -n "$N8N_ADMIN_PASSWORD" ] && update_env "N8N_ADMIN_PASSWORD" "$N8N_ADMIN_PASSWORD"
update_env "TIMEZONE" "$TIMEZONE"

# Ensure backups directory exists for the backup container volume mount
mkdir -p "$SCRIPT_DIR/backups"

# Determine step count
USE_NGROK=false
[ -n "$NGROK_AUTHTOKEN" ] && USE_NGROK=true
TOTAL=$( [ "$USE_NGROK" = true ] && echo 4 || echo 2 )
STEP=0

# Stop existing containers before rebuild
docker compose down --remove-orphans 2>/dev/null || true

# Build
STEP=$((STEP+1))
echo "[$STEP/$TOTAL] Building image..."
docker compose build

if [ "$USE_NGROK" = true ]; then
  # Start ngrok
  STEP=$((STEP+1))
  echo "[$STEP/$TOTAL] Starting ngrok..."
  docker compose up -d ngrok

  # Wait for ngrok tunnel
  STEP=$((STEP+1))
  echo "[$STEP/$TOTAL] Waiting for ngrok tunnel..."
  WEBHOOK_URL=""
  for i in $(seq 1 30); do
    WEBHOOK_URL=$(curl -s http://localhost:4040/api/tunnels \
      | python3 -c "import sys,json; t=json.load(sys.stdin).get('tunnels',[]); print(t[0]['public_url']) if t else sys.exit(1)" 2>/dev/null || true)
    [ -n "$WEBHOOK_URL" ] && break
    sleep 1
  done

  if [ -z "$WEBHOOK_URL" ]; then
    echo "ERROR: ngrok tunnel could not be established within 30 seconds."
    exit 1
  fi
  echo "      URL: $WEBHOOK_URL"
  update_env "WEBHOOK_URL" "$WEBHOOK_URL"
fi

# Auto-restore latest backup if data volume does not exist
if ! docker volume inspect n8n-docker_n8n_data &>/dev/null; then
    LATEST_BACKUP=$(ls -t "$SCRIPT_DIR/backups"/n8n-backup-*.tar.gz 2>/dev/null | head -1 || true)
    if [ -n "$LATEST_BACKUP" ]; then
        echo "Restoring latest backup: $(basename "$LATEST_BACKUP")..."
        docker compose create n8n 2>/dev/null || true
        docker run --rm \
            -v n8n-docker_n8n_data:/data \
            -v "$SCRIPT_DIR/backups":/backup \
            alpine:3 sh -c "cd /data && tar xzf /backup/$(basename "$LATEST_BACKUP")"
        echo "Restore complete."
    fi
fi

# Start n8n and backup
STEP=$((STEP+1))
echo "[$STEP/$TOTAL] Starting n8n..."
docker compose up -d n8n backup

# Wait for n8n and auto-complete owner setup on first run
for i in $(seq 1 60); do
  STATUS=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:5678/healthz 2>/dev/null || true)
  [ "$STATUS" = "200" ] && break
  sleep 1
done

curl -s -o /dev/null \
  -X POST http://localhost:5678/rest/owner/setup \
  -H "Content-Type: application/json" \
  -d "{\"email\":\"$N8N_ADMIN_EMAIL\",\"firstName\":\"Admin\",\"lastName\":\"User\",\"password\":\"$N8N_ADMIN_PASSWORD\"}" 2>/dev/null || true

echo ""
echo "Ready!"
echo "  n8n  -> http://localhost:5678"
if [ "$USE_NGROK" = true ]; then
  echo "  ngrok      -> http://localhost:4040"
  echo "  Public URL -> $WEBHOOK_URL"
fi
