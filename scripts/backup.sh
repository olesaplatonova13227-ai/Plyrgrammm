#!/usr/bin/env bash
set -Eeuo pipefail

# Run from the project directory on the production host.
# Creates a PostgreSQL dump plus a compressed copy of the persistent upload volume.
BACKUP_DIR="${BACKUP_DIR:-./backups}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
DB_FILE="$BACKUP_DIR/plyrgram-db-$STAMP.sql.gz"
MEDIA_FILE="$BACKUP_DIR/plyrgram-media-$STAMP.tar.gz"

command -v docker >/dev/null || { echo "docker is required" >&2; exit 1; }
docker compose exec -T db sh -lc 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB"' | gzip -9 > "$DB_FILE"
UPLOAD_VOLUME="$(docker volume ls -q --filter label=com.docker.compose.volume=plyrgram_uploads | head -n 1)"
if [ -z "$UPLOAD_VOLUME" ]; then
  echo "Could not locate the Compose plyrgram_uploads volume; inspect docker volume ls first." >&2
  exit 1
fi
docker run --rm \
  -v "$UPLOAD_VOLUME:/uploads:ro" \
  -v "$(cd "$BACKUP_DIR" && pwd):/backup" \
  alpine:3.20 sh -lc "tar -czf /backup/$(basename "$MEDIA_FILE") -C /uploads ."

test -s "$DB_FILE" && test -s "$MEDIA_FILE"
chmod 600 "$DB_FILE" "$MEDIA_FILE"
echo "Backup created: $DB_FILE and $MEDIA_FILE"
echo "Copy both files off-host and test restoration regularly."
