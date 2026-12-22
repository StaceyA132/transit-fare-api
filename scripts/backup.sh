#!/usr/bin/env bash
# Back up the app schema with Oracle Data Pump (expdp) and copy the dump out of the container.
# Keeps the newest $KEEP backups (default 7) in ./backups.
# Usage: ./scripts/backup.sh            (run from anywhere; cron friendly)
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source .env

KEEP="${KEEP:-7}"
BACKUP_DIR="backups"
STAMP="$(date -u +%Y%m%d_%H%M%S)"
DUMP="fares_${STAMP}.dmp"
LOGFILE="fares_${STAMP}.log"
CONTAINER_DIR="/opt/oracle/oradata/backups"
SCHEMA="${DB_USER:-fares}"

log() { printf '[backup] %s\n' "$*"; }

mkdir -p "$BACKUP_DIR"

log "Preparing Data Pump directory inside the database container."
docker compose exec -T db mkdir -p "$CONTAINER_DIR"
docker compose exec -T db sqlplus -s "system/${ORACLE_PASSWORD}@FREEPDB1" <<SQL
WHENEVER SQLERROR EXIT FAILURE
CREATE OR REPLACE DIRECTORY fare_backup_dir AS '${CONTAINER_DIR}';
EXIT
SQL

log "Exporting schema ${SCHEMA} to ${DUMP}."
docker compose exec -T db expdp "system/${ORACLE_PASSWORD}@FREEPDB1" \
    schemas="${SCHEMA}" directory=fare_backup_dir \
    dumpfile="${DUMP}" logfile="${LOGFILE}" >/dev/null

docker compose cp "db:${CONTAINER_DIR}/${DUMP}" "${BACKUP_DIR}/${DUMP}"
docker compose cp "db:${CONTAINER_DIR}/${LOGFILE}" "${BACKUP_DIR}/${LOGFILE}"
docker compose exec -T db rm -f "${CONTAINER_DIR}/${DUMP}" "${CONTAINER_DIR}/${LOGFILE}"
gzip -f "${BACKUP_DIR}/${DUMP}"

log "Saved ${BACKUP_DIR}/${DUMP}.gz ($(du -h "${BACKUP_DIR}/${DUMP}.gz" | cut -f1))."

# Retention: delete everything but the newest $KEEP dumps (and their logs).
# File names carry a UTC timestamp, so a reverse name sort is newest first.
shopt -s nullglob
backups=("${BACKUP_DIR}"/fares_*.dmp.gz)
mapfile -t old < <(printf '%s\n' "${backups[@]}" | sort -r | tail -n +"$((KEEP + 1))")
for file in "${old[@]}"; do
    rm -f "$file" "${file%.dmp.gz}.log"
    log "Removed old backup $(basename "$file")."
done
