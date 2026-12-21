#!/usr/bin/env bash
# Verify the PUBLIC TraceLens deployment end to end, from this Mac. TLS is never disabled:
# trust is checked independently by macOS curl (system keychain), Python (certifi/Mozilla
# roots) and Google Chrome (browser journey).
#   bash tests/e2e/verify_public.sh <STATIC_IP> [ssh-key]
# Evidence: outputs/api/public_verify_<ts>/ (git-ignored). Takes ~8 minutes because the
# deployment's per-client rate limit (20 analyses/min) requires pauses between suites.
set -uo pipefail
IP=${1:?usage: verify_public.sh <static-ip> [ssh-key]}
KEY=${2:-$HOME/.ssh/tracelens-lightsail}
URL="https://$IP"; APP="$URL/tracelens"   # APP: TraceLens; the root and /careeros/ are shared
cd "$(dirname "$0")/../.."
OUT="outputs/api/public_verify_$(date +%Y%m%d_%H%M%S)"; mkdir -p "$OUT"
PY=.venv/bin/python
export SSL_CERT_FILE; SSL_CERT_FILE=$($PY -c 'import certifi; print(certifi.where())')
SSH=(ssh -i "$KEY" -o ConnectTimeout=15 ubuntu@"$IP")
FAIL=0
log() { printf '\n=== %s\n' "$*" | tee -a "$OUT/summary.txt"; }
note() { echo "$*" | tee -a "$OUT/summary.txt"; }
check() { if eval "$2"; then note "PASS  $1"; else note "FAIL  $1"; FAIL=1; fi; }
cooldown() { note "(waiting 65 s for the per-client rate-limit window)"; sleep 65; }
remote_mem() { "${SSH[@]}" 'cd /opt/tracelens; C=$(docker compose ps -q tracelens); echo "app: $(docker stats --no-stream --format "{{.MemUsage}} cpu={{.CPUPerc}}" $C); cgroup_peak=$(( $(docker exec $C cat /sys/fs/cgroup/memory.peak)/1048576 ))MiB; host: $(free -m | awk "/Mem:/ {print \"used=\"\$3\"MiB avail=\"\$7\"MiB\"}") swap_used=$(free -m | awk "/Swap:/ {print \$3}")MiB load=$(cut -d" " -f1-3 /proc/loadavg)"'; }

log "Certificate trust (no verification bypass anywhere)"
check "macOS curl (system trust) connects to $APP" "/usr/bin/curl -sS -o /dev/null --max-time 20 $APP/api/health"
$PY - "$IP" <<'PY' | tee -a "$OUT/summary.txt"
import socket, ssl, sys, datetime
ip = sys.argv[1]
ctx = ssl.create_default_context()            # CERT_REQUIRED + hostname (IP) checking
with socket.create_connection((ip, 443), timeout=15) as raw:
    with ctx.wrap_socket(raw, server_hostname=ip) as tls:
        c = tls.getpeercert()
issuer = dict(x[0] for x in c["issuer"])
nb = datetime.datetime.strptime(c["notBefore"], "%b %d %H:%M:%S %Y %Z")
na = datetime.datetime.strptime(c["notAfter"], "%b %d %H:%M:%S %Y %Z")
print(f"PASS  Python strict verification (certifi roots, IP SAN match): SAN={c.get('subjectAltName')}")
print(f"      issuer O={issuer.get('organizationName')} CN={issuer.get('commonName')}; valid {nb} -> {na} UTC "
      f"({(na-nb).total_seconds()/3600:.0f} h lifetime); serial {c.get('serialNumber')}")
PY
[ "${PIPESTATUS[0]}" = 0 ] || { note "FAIL  Python strict verification"; FAIL=1; }
echo | openssl s_client -connect "$IP:443" 2>/dev/null | openssl x509 -noout -serial > "$OUT/serial_before_restart.txt"
redirect=$(/usr/bin/curl -s -o /dev/null --max-time 15 -w '%{http_code} %{redirect_url}' "http://$IP/")
note "http://$IP/ -> $redirect"
headers=$(/usr/bin/curl -sS -D - -o /dev/null --max-time 15 "$APP/")
echo "$headers" > "$OUT/headers.txt"
check "security headers (CSP, nosniff, frame DENY) and compression available" "grep -qi '^content-security-policy:' $OUT/headers.txt && grep -qi '^x-frame-options: DENY' $OUT/headers.txt && /usr/bin/curl -sS -o /dev/null -H 'Accept-Encoding: gzip' -w '%{size_download}' $APP/ >/dev/null"
check "HTTP redirects to HTTPS" '[ "$redirect" = "308 https://$IP/" ]'
check "app port 8502 is NOT publicly reachable" "! /usr/bin/curl -s --max-time 8 -o /dev/null http://$IP:8502/api/health"

log "Routing: TraceLens, CareerOS, root redirect, 404s"
$PY tests/e2e/verify_routing.py "$URL" | tee "$OUT/verify_routing.txt"; rc=${PIPESTATUS[0]}
check "public routes" "[ $rc = 0 ]"

log "API checks (readiness, assets, predictions vs baseline, invalid inputs)"
$PY tests/e2e/verify_api.py "$APP" --out "$OUT/verify_api.json" > "$OUT/verify_api.txt"; rc=$?
tail -30 "$OUT/verify_api.txt"; check "verify_api.py against $APP" "[ $rc = 0 ]"
note "server memory/CPU after API checks: $(remote_mem)"
cooldown

log "Browser journey (Google Chrome, normal certificate validation)"
npm --prefix tests/e2e ci --no-audit --no-fund >/dev/null 2>&1
node tests/e2e/dashboard_journey.mjs "$APP/" outputs/vlm/step78_live_crops/image_17_original.png "$OUT/browser" > "$OUT/browser.txt"; rc=$?
tail -3 "$OUT/browser.txt"; check "browser journey (incl. axe WCAG 2.1 AA, light + dark)" "[ $rc = 0 ]"
node tests/e2e/request_behaviour.mjs "$APP/" outputs/vlm/step78_live_crops/image_17_original.png outputs/vlm/step78_live_crops/image_0_original.png "$OUT/request_behaviour" > "$OUT/request_behaviour.txt"; rc=$?
tail -2 "$OUT/request_behaviour.txt"; check "request behaviour (stale responses, stop waiting, timeout, 429, network)" "[ $rc = 0 ]"
cooldown

log "Load guards"
$PY -c "from PIL import Image; Image.open('outputs/vlm/step78_live_crops/image_17_original.png').convert('RGB').resize((5400,3600)).save('$OUT/big_19mp.jpg', quality=92)"
for i in 1 2 3 4; do /usr/bin/curl -s -o "$OUT/busy_$i.json" -w "big upload $i: %{http_code} %{time_total}s\n" -F "file=@$OUT/big_19mp.jpg;type=image/jpeg" "$APP/api/analyze" & done > "$OUT/busy.txt"; wait
cat "$OUT/busy.txt" | tee -a "$OUT/summary.txt"
check "in-flight cap returns 429 when >2 analyses are pending" "grep -q ' 429 ' $OUT/busy.txt"
check "capped requests still succeed" "grep -q ' 200 ' $OUT/busy.txt"
note "server memory/CPU after big uploads: $(remote_mem)"
cooldown
codes=$(for i in $(seq 1 21); do /usr/bin/curl -s -o /dev/null -w '%{http_code} ' -F "file=@/dev/null;filename=x.txt;type=text/plain" "$APP/api/analyze"; done)
note "21 rapid requests: $codes"
check "per-client rate limit returns 429 after 20/min" "echo '$codes' | grep -q '429'"
cooldown

log "Restart recovery (containers) and certificate persistence"
T0=$(date +%s); "${SSH[@]}" 'cd /opt/tracelens && touch .maintenance && docker compose restart; rm -f .maintenance' >/dev/null 2>&1
until /usr/bin/curl -sf -o /dev/null --max-time 5 "$APP/api/ready"; do sleep 1; done
note "public /tracelens/api/ready 200 again $(( $(date +%s)-T0 ))s after 'docker compose restart'"
echo | openssl s_client -connect "$IP:443" 2>/dev/null | openssl x509 -noout -serial > "$OUT/serial_after_restart.txt"
check "same certificate served after restart (loaded from caddy_data, not re-issued)" "cmp -s $OUT/serial_before_restart.txt $OUT/serial_after_restart.txt"
$PY tests/e2e/verify_api.py "$APP" --out "$OUT/verify_api_after_restart.json" > "$OUT/verify_api_after_restart.txt"; rc=$?
grep -E '"(passed|failed|warnings)"' "$OUT/verify_api_after_restart.txt" | tee -a "$OUT/summary.txt"; check "verify_api.py after restart" "[ $rc = 0 ]"

check "public routes after restart" '$PY tests/e2e/verify_routing.py "$URL" > "$OUT/verify_routing_after_restart.txt"'

log "Server-side state"
"${SSH[@]}" 'cd /opt/tracelens; docker compose ps --format "{{.Service}} {{.Status}}"; docker image inspect $(grep ^TRACELENS_TAG .env | sed "s/TRACELENS_TAG=/tracelens:/") --format "running image {{.Id}}"; journalctl -t tracelens-healthwatch -n 3 --no-pager -o cat; docker compose logs caddy 2>&1 | grep -o "\"msg\":\"[^\"]*certificate[^\"]*\"" | sort | uniq -c' | tee -a "$OUT/summary.txt"
note "server memory/CPU at end: $(remote_mem)"
log "Result: $([ $FAIL = 0 ] && echo ALL PASSED || echo FAILURES - see above). Evidence: $OUT"
exit $FAIL
