#!/usr/bin/env bash
# Rehearse the production routing locally: deploy/lightsail/compose.yaml and its Caddyfile, over plain
# HTTP on http://127.0.0.1:18080 (only the Let's Encrypt block is removed). From the project root:
#   bash scripts/verify_routing.sh <tracelens-image-tag> [careeros-image]
# Checks every public route, then runs the API and prediction checks under /tracelens/. Without a CareerOS
# image, a stub stands in for it. Uses its own Compose project; KEEP=1 leaves it running.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v docker >/dev/null || export PATH="/Applications/Docker.app/Contents/Resources/bin:$PATH"
export TRACELENS_TAG=${1:?usage: verify_routing.sh <tracelens-image-tag> [careeros-image]}
export TRACELENS_SITE_ADDRESS=127.0.0.1 TRACELENS_HTTP_BIND=127.0.0.1:18080 TRACELENS_HTTPS_BIND=127.0.0.1:18443
CAREEROS_IMAGE=${2:-}
BASE=http://127.0.0.1:18080
mkdir -p outputs/api   # git-ignored, and inside the project so that Docker Desktop can mount it
WORK=$(mktemp -d "$PWD/outputs/api/routing.XXXXXX")

docker run --rm -e TRACELENS_SITE_ADDRESS=203.0.113.10 -e TRACELENS_ACME_CA=https://acme-v02.api.letsencrypt.org/directory \
  -v "$PWD/deploy/lightsail/Caddyfile:/etc/caddy/Caddyfile:ro" caddy:2.11.9-alpine \
  caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >"$WORK/validate.txt" 2>&1 || { cat "$WORK/validate.txt"; exit 1; }
echo "PASS  production Caddyfile is valid"

python3 - "$WORK/Caddyfile" <<'PY'
import re, sys
text = open("deploy/lightsail/Caddyfile").read()
text, tls = re.subn(r"\n\ttls \{\n.*?\n\t\}\n", "\n", text, flags=re.S)
text, site = re.subn(r"^\{\$TRACELENS_SITE_ADDRESS\} \{", ":80 {", text, flags=re.M)
assert (tls, site) == (1, 1), "Caddyfile layout changed: update scripts/verify_routing.sh"
open(sys.argv[1], "w").write(text)
PY
{
  echo "services:"
  echo "  caddy:"
  echo "    volumes: ['$WORK/Caddyfile:/etc/caddy/Caddyfile:ro']"
  echo "  careeros:"
  if [ -n "$CAREEROS_IMAGE" ]; then
    echo "    image: $CAREEROS_IMAGE"
    echo "    environment: { TRUST_PROXY: uniquelocal }"
  else
    echo "    image: caddy:2.11.9-alpine"
    echo "    command: [caddy, respond, --listen, ':3000', --body, 'CareerOS stub']"
  fi
} > "$WORK/override.yaml"

COMPOSE=(docker compose -p tracelens-routing -f deploy/lightsail/compose.yaml -f "$WORK/override.yaml")
cleanup() {
  if [ "${KEEP:-0}" = 1 ]; then echo "Left running at $BASE/ (stop: docker compose -p tracelens-routing down -v; rm -r $WORK)"; return; fi
  "${COMPOSE[@]}" down -v >/dev/null 2>&1 || true; rm -rf "$WORK"
}
trap cleanup EXIT
"${COMPOSE[@]}" up -d --wait --wait-timeout 240 || { "${COMPOSE[@]}" logs --tail 50; exit 1; }

python3 tests/e2e/verify_routing.py "$BASE"
python3 tests/e2e/verify_api.py "$BASE/tracelens"
