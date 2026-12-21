#!/usr/bin/env bash
# Scenario tests for deploy/lightsail/healthwatch.sh with stub docker/curl/openssl/logger.
# Needs GNU coreutils (Linux). On macOS run it in a container:
#   docker run --rm -v "$PWD":/w -w /w python:3.12.16-slim-bookworm bash tests/deploy/test_healthwatch.sh
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
WATCH="$ROOT/deploy/lightsail/healthwatch.sh"
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/app"
echo "TRACELENS_SITE_ADDRESS=203.0.113.10" > "$WORK/app/.env"

cat > "$WORK/bin/docker" <<'EOF'
#!/usr/bin/env bash
# FAKE_RECOVERS: every service is healthy from the 3rd `compose ps` on (i.e. on the re-check)
n=$(cat "$CALLS.n" 2>/dev/null || echo 0); [ "$1 $2" = "compose ps" ] && { n=$((n+1)); echo $n > "$CALLS.n"; }
[ -n "${FAKE_RECOVERS:-}" ] && [ "$n" -gt 2 ] && unset FAKE_TRACELENS_STATE FAKE_CADDY_STATE
case "$1 $2" in
  "compose ps") svc=${4}; var="FAKE_${svc^^}_STATE"; [ "${!var:-running/healthy}" = missing ] || echo "cid-$svc" ;;
  "compose restart"|"compose up") echo "$2 ${*: -1}" >> "$CALLS" ;;
  inspect*) cid=${*: -1}; svc=${cid#cid-}; var="FAKE_${svc^^}_STATE"; state=${!var:-running/healthy}
            if [[ "$3" == *Health* ]]; then echo "$state"; else echo "${state%%/*}"; fi ;;
esac
EOF
cat > "$WORK/bin/curl" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *acme* ]]; then exit "${FAKE_ACME_RC:-0}"; fi
if [[ "$*" == *"-K -"* ]]; then   # heartbeat: URL arrives on stdin, never in argv
  [[ "$*" == *hc-ping* ]] && { echo "URL IN ARGV" >> "$CALLS.hb"; exit 0; }
  url=$(sed -n 's/^url = "\(.*\)"$/\1/p'); data=""; prev=""
  for a in "$@"; do [ "$prev" = --data-raw ] && data=$a; prev=$a; done
  echo "$url $data" >> "$CALLS.hb"; exit 0
fi
echo "${*: -1}" > "$CALLS.url"
printf '%s' "${FAKE_HTTP_CODE:-200}"; exit "${FAKE_CURL_RC:-0}"
EOF
cat > "$WORK/bin/openssl" <<'EOF'
#!/usr/bin/env bash
[ "$1" = x509 ] && [ -n "${FAKE_CERT_HOURS:-}" ] && echo "notAfter=$(date -u -d "+${FAKE_CERT_HOURS} hours" '+%b %d %H:%M:%S %Y GMT')"
exit 0
EOF
printf '#!/usr/bin/env bash\nshift 3; echo "$*" >> "$LOG"\n' > "$WORK/bin/logger"
printf '#!/usr/bin/env bash\necho "Use%%"; echo " ${FAKE_DISK:-40}%%"\n' > "$WORK/bin/df"
printf '#!/usr/bin/env bash\necho "Mem: 1 2 3 4 5 900"\n' > "$WORK/bin/free"
chmod +x "$WORK/bin/"*

export PATH="$WORK/bin:$PATH" TRACELENS_DIR="$WORK/app" CALLS="$WORK/calls" LOG="$WORK/log"
export TRACELENS_HEALTHWATCH_STATE="$WORK/app/.restarts" CONFIRM_S=0
pass=0; fail=0
run() { : > "$CALLS"; : > "$LOG"; rm -f "$CALLS.n" "$CALLS.hb"; env "$@" bash "$WATCH" >/dev/null 2>&1; echo $?; }
expect() { if eval "$2"; then pass=$((pass+1)); echo "PASS  $1"; else fail=$((fail+1)); echo "FAIL  $1"; echo "      log: $(tr '\n' '|' < "$LOG")"; echo "      calls: $(tr '\n' '|' < "$CALLS")"; fi; }
reset_state() { rm -f "$TRACELENS_HEALTHWATCH_STATE"; }

reset_state; rc=$(run FAKE_CERT_HOURS=100)
expect "healthy: exit 0, no restarts, OK summary" '[ "$rc" = 0 ] && [ ! -s "$CALLS" ] && grep -Eq "^OK app=running/healthy edge=ok cert_hours_left=(99|100) " "$LOG"'

expect "public readiness is probed under /tracelens/" 'grep -qx "https://203.0.113.10/tracelens/api/ready" "$CALLS.url"'

reset_state; rc=$(run FAKE_TRACELENS_STATE=running/unhealthy FAKE_HTTP_CODE=503)
expect "app unhealthy: restarts the app only" '[ "$rc" = 1 ] && [ "$(cat "$CALLS")" = "restart tracelens" ] && grep -q "RECOVER restarting tracelens" "$LOG"'

reset_state; for _ in 1 2 3; do run FAKE_TRACELENS_STATE=running/unhealthy FAKE_HTTP_CODE=503 >/dev/null; done
rc=$(run FAKE_TRACELENS_STATE=running/unhealthy FAKE_HTTP_CODE=503)
expect "restarts are bounded: 4th failure escalates without restarting" '[ ! -s "$CALLS" ] && grep -q "ESCALATE tracelens" "$LOG" && [ "$(wc -l < "$TRACELENS_HEALTHWATCH_STATE")" -eq 3 ]'

reset_state; echo "$(( $(date +%s) - 7 * 3600 )) tracelens" > "$TRACELENS_HEALTHWATCH_STATE"

reset_state; rc=$(run FAKE_CADDY_STATE=missing FAKE_RECOVERS=1)
expect "transient outage (manual restart) recovers on re-check: no restart, budget unchanged" '[ ! -s "$CALLS" ] && grep -q "^TRANSIENT caddy" "$LOG" && [ ! -s "$TRACELENS_HEALTHWATCH_STATE" ]'

reset_state; touch "$WORK/app/.maintenance"; rc=$(run FAKE_TRACELENS_STATE=exited/unhealthy FAKE_HTTP_CODE=502); rm -f "$WORK/app/.maintenance"
expect "maintenance flag: logged, no restart, budget unchanged" '[ ! -s "$CALLS" ] && grep -q "^MAINTENANCE flag present" "$LOG" && [ ! -s "$TRACELENS_HEALTHWATCH_STATE" ]'

echo "$(( $(date +%s) - 7 * 3600 )) tracelens" >> "$TRACELENS_HEALTHWATCH_STATE"; echo "$(( $(date +%s) - 7 * 3600 )) tracelens" >> "$TRACELENS_HEALTHWATCH_STATE"
rc=$(run FAKE_TRACELENS_STATE=exited/unhealthy FAKE_HTTP_CODE=502)
expect "restarts older than the window are forgotten" '[ "$(cat "$CALLS")" = "restart tracelens" ]'

reset_state; rc=$(run FAKE_CURL_RC=60 FAKE_HTTP_CODE=000)
expect "TLS verification failure with healthy app: logged, NO restart" '[ "$rc" = 1 ] && [ ! -s "$CALLS" ] && grep -q "^TLS certificate/handshake failure (curl exit 60). App not restarted" "$LOG"'

reset_state; for _ in 1 2 3 4 5; do run FAKE_CURL_RC=35 FAKE_HTTP_CODE=000 >/dev/null; done
expect "repeated TLS failures never restart anything" '[ ! -s "$CALLS" ] && [ ! -s "$TRACELENS_HEALTHWATCH_STATE" ]'

reset_state; rc=$(run FAKE_CERT_HOURS=10 FAKE_ACME_RC=6)
expect "certificate near expiry: renewal failure + ACME unreachable logged, no restart" '[ "$rc" = 1 ] && [ ! -s "$CALLS" ] && grep -Eq "CERT expires in (9|10)h: renewal is failing \\(Let.s Encrypt API UNREACHABLE" "$LOG"'

reset_state; rc=$(run FAKE_CERT_HOURS=10)
expect "certificate near expiry with ACME reachable is distinguished" 'grep -q "Let.s Encrypt API reachable" "$LOG"'

reset_state; rc=$(run FAKE_CADDY_STATE=exited/none)
expect "proxy container down: restarts Caddy, not the app" '[ "$(cat "$CALLS")" = "restart caddy" ] && grep -q "edge=proxy-exited" "$LOG"'

reset_state; rc=$(run FAKE_TRACELENS_STATE=running/starting FAKE_HTTP_CODE=503)
expect "app warming up: no restart" '[ ! -s "$CALLS" ] && grep -q "APP starting" "$LOG"'

reset_state; rc=$(run FAKE_HTTP_CODE=502)
expect "proxy error while the app is healthy: logged as EDGE, no restart" '[ ! -s "$CALLS" ] && grep -q "EDGE proxy returned HTTP 502 although the app is healthy" "$LOG"'

reset_state; rc=$(run FAKE_DISK=91)
expect "disk pressure is reported" 'grep -q "DISK 91% used" "$LOG" && [ "$rc" = 1 ]'


# ---- heartbeat (notification path) ----
reset_state; rc=$(run FAKE_CERT_HOURS=100)
expect "no heartbeat URL configured: nothing is pinged" '[ ! -e "$CALLS.hb" ]'
echo "TRACELENS_HEARTBEAT_URL=https://hc-ping.example/uuid" >> "$WORK/app/.env"
reset_state; rc=$(run FAKE_CERT_HOURS=100)
expect "healthy: pings the success URL with the summary, URL not in argv or log" 'grep -q "^https://hc-ping.example/uuid OK app=running/healthy" "$CALLS.hb" && ! grep -q "URL IN ARGV" "$CALLS.hb" && ! grep -q hc-ping "$LOG" && grep -q "^HEARTBEAT sent success signal" "$LOG"'
reset_state; rc=$(run FAKE_CERT_HOURS=30)
expect "certificate under 48 h without renewal: DEGRADED and pings /fail" '[ "$rc" = 1 ] && grep -q "^https://hc-ping.example/uuid/fail DEGRADED" "$CALLS.hb" && grep -q "^CERT expires in" "$LOG"'
reset_state; rc=$(run FAKE_CURL_RC=60 FAKE_HTTP_CODE=000)
expect "TLS failure: pings /fail, still no restart" '[ ! -s "$CALLS" ] && grep -q "^https://hc-ping.example/uuid/fail DEGRADED" "$CALLS.hb"'
sed -i "/TRACELENS_HEARTBEAT_URL/d" "$WORK/app/.env"

echo; echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
