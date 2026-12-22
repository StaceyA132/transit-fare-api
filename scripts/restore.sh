#!/usr/bin/env bash
# Restore the app schema from a Data Pump backup made by backup.sh.
# Usage: ./scripts/restore.sh backups/fares_20261222_101500.dmp.gz
set -euo pipefail

[[ $# -eq 1 && -f "$1" ]] || { echo "Usage: $0 backups/fares_<timestamp>.dmp.gz" >&2; exit 1; }

cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source .env

ARCHIVE="$1"
DUMP="$(basename "${ARCHIVE%.gz}")"
CONTAINER_DIR="/opt/oracle/oradata/backups"
SCHEMA="${DB_USER:-fares}"

echo "[restore] This replaces every table in schema ${SCHEMA}. Press Ctrl+C within 5 seconds to cancel."
sleep 5

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
gunzip -c "$ARCHIVE" > "${tmp}/${DUMP}"

docker compose exec -T db mkdir -p "$CONTAINER_DIR"
docker compose exec -T db sqlplus -s "system/${ORACLE_PASSWORD}@FREEPDB1" <<SQL
WHENEVER SQLERROR EXIT FAILURE
CREATE OR REPLACE DIRECTORY fare_backup_dir AS '${CONTAINER_DIR}';
EXIT
SQL
docker compose cp "${tmp}/${DUMP}" "db:${CONTAINER_DIR}/${DUMP}"
docker compose exec -T -u root db chown oracle "${CONTAINER_DIR}/${DUMP}" 2>/dev/null || true

docker compose exec -T db impdp "system/${ORACLE_PASSWORD}@FREEPDB1" \
    schemas="${SCHEMA}" directory=fare_backup_dir dumpfile="${DUMP}" \
    table_exists_action=replace logfile="restore_${DUMP%.dmp}.log" >/dev/null || {
        # impdp exits non-zero for "already exists" notices on the package, views and user,
        # which are expected because the schema is still there. Show anything else.
        docker compose exec -T db grep -E '^ORA-' "${CONTAINER_DIR}/restore_${DUMP%.dmp}.log" \
            | grep -vE 'ORA-(31684|39111)' >&2 || echo "[restore] Only expected 'already exists' notices."
    }

docker compose exec -T db rm -f "${CONTAINER_DIR}/${DUMP}"
echo "[restore] Done. Restart the API to refresh connections: docker compose restart api"
