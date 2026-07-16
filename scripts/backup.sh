#!/usr/bin/env bash
# Back up the OLD Umami PostgreSQL (Runflare managed Postgres) to a custom-format dump.
#
# The Runflare Postgres host is internal (umami-azt-service:5432) and usually NOT
# reachable from outside. Run this from a shell that CAN reach it:
#   - a console/shell inside the Runflare environment, OR
#   - a one-off container attached to the same private network, OR
#   - if Runflare exposes an external Postgres endpoint, use that host instead.
#
# Usage:
#   export SRC_DATABASE_URL='postgresql://USER:PASS@umami-azt-service:5432/umamilvd_db'
#   ./scripts/backup.sh
#
# Output: umami-backup-YYYYMMDD.dump  (custom format, use restore.sh to load)
set -euo pipefail

: "${SRC_DATABASE_URL:?Set SRC_DATABASE_URL to the OLD Umami Postgres connection string}"

STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="umami-backup-${STAMP}.dump"

echo ">> Dumping from source Postgres to ${OUT} ..."
pg_dump "${SRC_DATABASE_URL}" \
  --format=custom \
  --no-owner \
  --no-privileges \
  --verbose \
  --file="${OUT}"

echo ">> Done. Verifying dump is readable ..."
pg_restore --list "${OUT}" >/dev/null
echo ">> OK. Backup written: ${OUT} ($(du -h "${OUT}" | cut -f1))"
echo ">> Copy this file to the new server, then run scripts/restore.sh there."
