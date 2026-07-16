#!/usr/bin/env bash
# Restore an Umami dump into the NEW server's Postgres.
#
# Run this AFTER `docker compose up -d` (so the `db` service exists and is healthy).
# It loads the dump into the running compose Postgres container.
#
# Usage:
#   ./scripts/restore.sh umami-backup-YYYYMMDD-HHMMSS.dump
#
# If your Postgres is NOT the compose container (e.g. a managed DB), set
# DEST_DATABASE_URL and it will restore over the network instead:
#   DEST_DATABASE_URL='postgresql://USER:PASS@host:5432/umami' ./scripts/restore.sh file.dump
set -euo pipefail

DUMP="${1:?Pass the dump file path, e.g. ./scripts/restore.sh umami-backup-20260715.dump}"
[ -f "$DUMP" ] || { echo "Dump not found: $DUMP" >&2; exit 1; }

# Load POSTGRES_* from .env if present (for the compose path).
if [ -f .env ]; then set -a; . ./.env; set +a; fi

if [ -n "${DEST_DATABASE_URL:-}" ]; then
  echo ">> Restoring into managed DB via DEST_DATABASE_URL ..."
  pg_restore --clean --if-exists --no-owner --no-privileges --verbose \
    --dbname="${DEST_DATABASE_URL}" "$DUMP"
else
  : "${POSTGRES_USER:?Set POSTGRES_USER (or DEST_DATABASE_URL)}"
  : "${POSTGRES_DB:?Set POSTGRES_DB (or DEST_DATABASE_URL)}"
  echo ">> Restoring into compose service 'db' ..."
  # Umami must be stopped during restore so it doesn't hold connections / re-run migrations.
  docker compose stop umami || true
  docker compose exec -T db \
    pg_restore --clean --if-exists --no-owner --no-privileges --verbose \
    --username="${POSTGRES_USER}" --dbname="${POSTGRES_DB}" < "$DUMP"
  docker compose start umami
fi

echo ">> Restore complete. Open the site and check historical stats + admin login."
echo ">> websiteId stays the same, so the web tracking script needs no changes."
