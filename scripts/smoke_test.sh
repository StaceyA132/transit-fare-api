#!/usr/bin/env bash
# Quick check that a running deployment answers correctly. Read-only: it makes no sales.
# Usage: ./scripts/smoke_test.sh [base_url]     default http://localhost:8080
set -uo pipefail

BASE="${1:-http://localhost:8080}"
failures=0

check() {
    local path="$1" expected="$2"
    local code
    code="$(curl -s -o /dev/null -w '%{http_code}' "${BASE}${path}")"
    if [[ "$code" == "$expected" ]]; then
        printf '  ok    %s %s\n' "$code" "$path"
    else
        printf '  FAIL  %s %s (expected %s)\n' "$code" "$path" "$expected"
        failures=$((failures + 1))
    fi
}

echo "Smoke testing ${BASE}"
check "/" 200
check "/api/health" 200
check "/api/products" 200
check "/api/machines" 200
check "/api/quote?product=SINGLE_RIDE&rider_type=REDUCED&quantity=2" 200
check "/api/quote?product=NOPE" 404
check "/api/reports/daily" 200

if (( failures > 0 )); then
    echo "${failures} check(s) failed."
    exit 1
fi
echo "All checks passed."
