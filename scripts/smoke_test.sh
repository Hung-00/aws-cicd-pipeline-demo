#!/usr/bin/env bash
# Post-deploy smoke test: health + version check + full CRUD round-trip.
# Usage: smoke_test.sh <api_base_url> [expected_version]
set -euo pipefail

BASE="${1%/}"
EXPECTED_VERSION="${2:-}"

fail() { echo "SMOKE TEST FAILED: $*" >&2; exit 1; }

echo "-> GET $BASE/health"
for i in $(seq 1 10); do
  health=$(curl -sf "$BASE/health") && break
  echo "   not ready yet (attempt $i), retrying in 3s"; sleep 3
done
[ -n "${health:-}" ] || fail "/health unreachable"
echo "   $health"
echo "$health" | jq -e '.status == "ok"' >/dev/null || fail "unexpected health payload"
if [ -n "$EXPECTED_VERSION" ]; then
  echo "$health" | jq -e --arg v "$EXPECTED_VERSION" '.version == $v' >/dev/null \
    || fail "version mismatch, expected $EXPECTED_VERSION"
fi

echo "-> POST $BASE/items"
created=$(curl -sf -X POST "$BASE/items" -H 'Content-Type: application/json' -d '{"name":"smoke-test"}') \
  || fail "create failed"
id=$(echo "$created" | jq -r '.id')

echo "-> GET $BASE/items/$id"
curl -sf "$BASE/items/$id" | jq -e '.name == "smoke-test"' >/dev/null || fail "read-back failed"

echo "-> DELETE $BASE/items/$id"
curl -sf -X DELETE "$BASE/items/$id" -o /dev/null || fail "delete failed"

echo "Smoke test passed."
