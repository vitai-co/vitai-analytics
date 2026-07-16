#!/usr/bin/env bash
# Robust Umami DB migration over a flaky/unstable link (e.g. Iran <-> Runflare).
#
# Why not a plain pg_dump | pg_restore? On an unstable link the single long COPY
# of the big tables (website_event, event_data) drops mid-transfer. This script:
#   1. base dump = schema + tiny tables only (fast, survives), restored to dest
#   2. session / session_data copied as full CSV (small)
#   3. website_event / event_data copied DAY BY DAY as CSV, each COPY atomic so a
#      mid-transfer drop leaves no partial rows -> the day is simply retried
#   4. verifies src vs dest row counts at the end
#
# Requirements: docker (uses postgres:18-alpine), and a .env with:
#   POSTGRES_DB_URI     = source (old) Postgres connection string
#   POSTGRES_NEWDB_URI  = destination (new) Postgres connection string
#
# Usage:  ./scripts/migrate.sh
# Adjust DATE_FROM / DATE_TO below to cover your data's created_at span.
set -uo pipefail
export MSYS_NO_PATHCONV=1   # stop Git-Bash from mangling in-container /work paths

cd "$(dirname "$0")/.."
[ -f .env ] || { echo "Missing .env (copy .env.example)"; exit 1; }
set -a; . ./.env; set +a
: "${POSTGRES_DB_URI:?set POSTGRES_DB_URI in .env}"
: "${POSTGRES_NEWDB_URI:?set POSTGRES_NEWDB_URI in .env}"

WORKDIR="$(pwd)"
CSV_REL="backups/csv"; mkdir -p "${WORKDIR}/${CSV_REL}"
IMG="postgres:18-alpine"
KA="keepalives=1&keepalives_idle=10&keepalives_interval=5&keepalives_count=6"
SRC="${POSTGRES_DB_URI}?${KA}"
DEST="${POSTGRES_NEWDB_URI}?${KA}"
DATE_FROM="${DATE_FROM:-2026-06-19}"
DATE_TO="${DATE_TO:-2026-07-16}"   # exclusive upper bound (loop stops when reached)

psql_src() { docker run --rm -e PGCONNECT_TIMEOUT=30 -v "${WORKDIR}:/work" "$IMG" psql "$SRC" -v ON_ERROR_STOP=1 "$@"; }
psql_dst() { docker run --rm -e PGCONNECT_TIMEOUT=30 -v "${WORKDIR}:/work" "$IMG" psql "$DEST" -v ON_ERROR_STOP=1 "$@"; }
retry() { local max=$1; shift; local n=0; until "$@"; do n=$((n+1)); [ $n -ge $max ] && { echo "!! gave up after $n: $*"; return 1; }; echo "   retry $n ..."; sleep 4; done; }

echo "==== STEP 1: base dump (schema + tiny tables) ===="
retry 8 docker run --rm -e PGCONNECT_TIMEOUT=30 -v "${WORKDIR}:/work" "$IMG" \
  pg_dump "$SRC" --format=custom --no-owner --no-privileges \
    --exclude-table-data=public.website_event \
    --exclude-table-data=public.event_data \
    --exclude-table-data=public.session \
    --exclude-table-data=public.session_data \
    --file=/work/backups/umami-base.dump || exit 1

echo "==== STEP 2: restore base into dest ===="
retry 4 docker run --rm -e PGCONNECT_TIMEOUT=30 -v "${WORKDIR}:/work" "$IMG" \
  pg_restore --no-owner --no-privileges --clean --if-exists -d "$DEST" /work/backups/umami-base.dump || exit 1

copy_full() { local t="$1"; echo ">> full copy: $t"
  retry 8 psql_src -c "\copy (SELECT * FROM ${t}) TO '/work/${CSV_REL}/${t}.csv' WITH (FORMAT csv)" || return 1
  retry 8 psql_dst -c "TRUNCATE ${t} CASCADE" || return 1
  retry 8 psql_dst -c "\copy ${t} FROM '/work/${CSV_REL}/${t}.csv' WITH (FORMAT csv)" || return 1; }

copy_day() { local t="$1" d="$2"
  retry 6 psql_src -c "\copy (SELECT * FROM ${t} WHERE created_at >= '${d} 00:00:00+00' AND created_at < '${d} 00:00:00+00'::timestamptz + interval '1 day') TO '/work/${CSV_REL}/${t}_${d}.csv' WITH (FORMAT csv)" || return 1
  retry 6 psql_dst -c "\copy ${t} FROM '/work/${CSV_REL}/${t}_${d}.csv' WITH (FORMAT csv)" || return 1
  echo "   ${t} ${d}: $(wc -l < "${WORKDIR}/${CSV_REL}/${t}_${d}.csv" | tr -d ' ') rows"; }

echo "==== STEP 3: session + session_data (full) ===="
copy_full session || exit 1
copy_full session_data || exit 1

echo "==== STEP 4: website_event + event_data (day chunks) ===="
retry 6 psql_dst -c "TRUNCATE website_event CASCADE" || exit 1
retry 6 psql_dst -c "TRUNCATE event_data CASCADE" || exit 1
DAYS=(); d="$DATE_FROM"; while [ "$d" != "$DATE_TO" ]; do DAYS+=("$d"); d=$(date -d "$d + 1 day" +%Y-%m-%d); done
for t in website_event event_data; do echo "-- $t --"; for d in "${DAYS[@]}"; do copy_day "$t" "$d" || exit 1; done; done

echo "==== STEP 5: verify row counts ===="
for t in website session session_data website_event event_data user team _prisma_migrations; do
  s=$(psql_src -tAc "select count(*) from \"$t\"" | tr -d ' \r')
  x=$(psql_dst -tAc "select count(*) from \"$t\"" | tr -d ' \r')
  [ "$s" = "$x" ] && f=OK || f="**MISMATCH**"
  printf "   %-20s src=%-8s dest=%-8s %s\n" "$t" "$s" "$x" "$f"
done
echo "==== MIGRATION DONE ===="
