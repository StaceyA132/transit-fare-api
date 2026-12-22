#!/usr/bin/env bash
# Start the whole stack (Oracle + API) with Docker Compose and wait until it is healthy.
# Usage: ./scripts/setup.sh
set -euo pipefail

cd "$(dirname "$0")/.."

log() { printf '[setup] %s\n' "$*"; }
fail() { printf '[setup] ERROR: %s\n' "$*" >&2; exit 1; }

command -v docker >/dev/null 2>&1 || fail "Docker is not installed. See https://docs.docker.com/get-docker/"
docker compose version >/dev/null 2>&1 || fail "Docker Compose v2 is required ('docker compose')."

if [[ ! -f .env ]]; then
    log "No .env found, creating one with random passwords."
    random_password() { LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16; }
    sed -e "s/^ORACLE_PASSWORD=.*/ORACLE_PASSWORD=Sys$(random_password)/" \
        -e "s/^DB_PASSWORD=.*/DB_PASSWORD=App$(random_password)/" \
        .env.example > .env
    chmod 600 .env
fi

# shellcheck disable=SC1091
source .env
port="${APP_PORT:-8080}"

log "Building and starting containers (the first Oracle start can take a minute)."
docker compose up -d --build

log "Waiting for the API on port ${port}."
for attempt in $(seq 1 60); do
    if curl -fsS "http://localhost:${port}/api/health" >/dev/null 2>&1; then
        log "Ready: http://localhost:${port}"
        exit 0
    fi
    sleep 5
    (( attempt % 6 == 0 )) && log "Still waiting... (${attempt}/60)"
done

docker compose logs --tail 40 api
fail "The API did not become healthy within 5 minutes."
