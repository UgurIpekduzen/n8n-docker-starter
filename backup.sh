#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "$SCRIPT_DIR/backups"

if docker volume inspect n8n-docker_n8n_data &>/dev/null; then
  FILE="$SCRIPT_DIR/backups/n8n-backup-$(date +%Y%m%d-%H%M%S).tar.gz"
  docker run --rm \
    -v n8n-docker_n8n_data:/data \
    -v "$SCRIPT_DIR/backups":/backup \
    alpine:3 tar czf "/backup/$(basename "$FILE")" -C /data .
  echo "Backup saved: $FILE"
  find "$SCRIPT_DIR/backups" -name "n8n-backup-*.tar.gz" -mtime +7 -delete 2>/dev/null || true
else
  echo "No data volume found, skipping backup."
fi
