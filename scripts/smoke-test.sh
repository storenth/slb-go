#!/usr/bin/env bash
# Smoke test for SLB: starts two TLS backends, starts SLB, verifies
# TLS passthrough, round-robin distribution, and status output.
#
# Prerequisites: openssl, curl, jq, and a built ./bin/slb.
# Used by .github/workflows/ci.yml but also runnable locally on Linux.
set -euo pipefail

SLB_BIN="${SLB_BIN:-./bin/slb}"
SOCK="/tmp/slb-smoke.sock"
LOG="/tmp/slb-smoke.log"

pass() { echo "  PASS: $*"; }
fail() { echo "  FAIL: $*" >&2; exit 1; }

# ── Cleanup on exit ────────────────────────────────────────────
SLB_PID=""
B1_PID=""
B2_PID=""
cleanup() {
    [ -n "$SLB_PID" ] && kill "$SLB_PID" 2>/dev/null || true
    [ -n "$B1_PID" ]  && kill "$B1_PID"  2>/dev/null || true
    [ -n "$B2_PID" ]  && kill "$B2_PID"  2>/dev/null || true
    rm -f "$SOCK"
}
trap cleanup EXIT

echo "=== SLB smoke test ==="

# ── Start two TLS backends (openssl s_server with -www) ────────
CERT="testdata/certs/backend-cert.pem"
KEY="testdata/certs/backend-key.pem"

[ -f "$CERT" ] || fail "missing $CERT — run ./scripts/gen_certs.sh first"
[ -f "$KEY" ]  || fail "missing $KEY — run ./scripts/gen_certs.sh first"

echo "Starting backends on :9443 and :9444..."
openssl s_server -accept 9443 -cert "$CERT" -key "$KEY" -www >/dev/null 2>&1 &
B1_PID=$!
openssl s_server -accept 9444 -cert "$CERT" -key "$KEY" -www >/dev/null 2>&1 &
B2_PID=$!

# Wait for backends to be ready (retry up to 5s)
for i in $(seq 1 10); do
    if curl -sk https://127.0.0.1:9443/ >/dev/null 2>&1 \
    && curl -sk https://127.0.0.1:9444/ >/dev/null 2>&1; then
        break
    fi
    sleep 0.5
done

# ── Start SLB ──────────────────────────────────────────────────
echo "Starting SLB..."
"$SLB_BIN" run --config config/dev.json --socket "$SOCK" >"$LOG" 2>&1 &
SLB_PID=$!

# Wait for SLB to be ready (retry up to 5s)
SLB_READY=false
for i in $(seq 1 10); do
    if "$SLB_BIN" status --socket "$SOCK" >/dev/null 2>&1; then
        SLB_READY=true
        break
    fi
    sleep 0.5
done
[ "$SLB_READY" = true ] || { echo "SLB failed to start. Log:"; cat "$LOG"; fail "SLB not ready"; }

# ── Test 1: TLS passthrough (client receives the backend's cert) ─
echo ""
echo "Test 1: TLS passthrough..."
CERT_SUBJECT=$(echo | openssl s_client -connect 127.0.0.1:8443 \
    -servername slb-test-backend 2>/dev/null \
    | openssl x509 -noout -subject 2>/dev/null || true)

if echo "$CERT_SUBJECT" | grep -q "slb-test-backend"; then
    pass "client received backend certificate ($CERT_SUBJECT)"
else
    fail "did not receive backend certificate. Got: $CERT_SUBJECT"
fi

# ── Test 2: Status output is valid JSON ────────────────────────
echo ""
echo "Test 2: status --json is valid JSON..."
STATUS_JSON=$("$SLB_BIN" status --socket "$SOCK" --json)
echo "$STATUS_JSON" | jq . >/dev/null 2>&1 \
    && pass "status is valid JSON" \
    || fail "status is not valid JSON: $STATUS_JSON"

# ── Test 3: Round-robin distribution ───────────────────────────
echo ""
echo "Test 3: round-robin distribution..."
TOTAL_BEFORE=$(echo "$STATUS_JSON" | jq '.services[0].total_connections')

# Send 4 requests through the SLB
for n in 1 2 3 4; do
    curl -sk https://127.0.0.1:8443/ >/dev/null 2>&1 || true
done
sleep 0.5

STATUS_AFTER=$("$SLB_BIN" status --socket "$SOCK" --json)
TOTAL_AFTER=$(echo "$STATUS_AFTER" | jq '.services[0].total_connections')
B0_CONNS=$(echo "$STATUS_AFTER" | jq '.services[0].backends[0].total_connections')
B1_CONNS=$(echo "$STATUS_AFTER" | jq '.services[0].backends[1].total_connections')

echo "  total_connections: before=$TOTAL_BEFORE  after=$TOTAL_AFTER"
echo "  backend[0] total: $B0_CONNS"
echo "  backend[1] total: $B1_CONNS"

[ "$TOTAL_AFTER" -ge 4 ] || fail "expected >= 4 total connections, got $TOTAL_AFTER"
[ "$B0_CONNS" -ge 1 ] || fail "backend[0] got no traffic"
[ "$B1_CONNS" -ge 1 ] || fail "backend[1] got no traffic"
pass "both backends received traffic"

# ── Test 4: Human-readable status ──────────────────────────────
echo ""
echo "Test 4: human-readable status..."
HUMAN_STATUS=$("$SLB_BIN" status --socket "$SOCK" 2>/dev/null || true)
echo "$HUMAN_STATUS" | grep -qiE 'service|backend|uptime' \
    && pass "human-readable status contains expected fields" \
    || fail "human-readable status missing expected fields: $HUMAN_STATUS"

# ── Test 5: Clean shutdown ─────────────────────────────────────
echo ""
echo "Test 5: clean shutdown..."
kill "$SLB_PID" 2>/dev/null || true
wait "$SLB_PID" 2>/dev/null || true
SLB_PID=""
sleep 0.5
[ -S "$SOCK" ] && fail "socket $SOCK still exists after shutdown" || pass "socket removed after shutdown"

echo ""
echo "=== All smoke tests PASSED ==="
