#!/usr/bin/env bash
# Run the full test suite against a throwaway Oracle container on port 1522,
# so your normal database (and its data) is never touched.
# Usage: ./scripts/run_tests.sh [extra pytest args]
set -euo pipefail

cd "$(dirname "$0")/.."
NAME="fare-test-db"
PORT="${TEST_DB_PORT:-1522}"

cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; }
trap cleanup EXIT
cleanup

echo "[tests] Starting a temporary Oracle database..."
docker run -d --name "$NAME" -p "127.0.0.1:${PORT}:1521" \
    -e ORACLE_PASSWORD=TestSys123 -e APP_USER=fares_test -e APP_USER_PASSWORD=TestPass123 \
    gvenzl/oracle-free:23-slim-faststart >/dev/null

for _ in $(seq 1 60); do
    docker exec "$NAME" healthcheck.sh >/dev/null 2>&1 && break
    sleep 3
done
docker exec "$NAME" healthcheck.sh >/dev/null || { docker logs --tail 30 "$NAME"; exit 1; }

echo "[tests] Database ready, running pytest."
TEST_DB_DSN="localhost:${PORT}/FREEPDB1" TEST_DB_USER=fares_test TEST_DB_PASSWORD=TestPass123 \
    python -m pytest "$@"
