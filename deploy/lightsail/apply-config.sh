#!/usr/bin/env bash
# Apply the Caddyfile, compose.yaml and healthwatch.sh to the instance, with validation, a backup and
# automatic rollback. The app image does not change (use ship-image.sh for a new release).
#   bash deploy/lightsail/apply-config.sh <STATIC_IP> [ssh-key]                      # from the Mac
#   /opt/tracelens/apply-config.sh --rollback /opt/tracelens/backups/<timestamp>     # on the instance
# Caddy runs with `admin off`, so it cannot be reloaded: it is restarted (about 1 s, all sites). The app
# container is recreated only if its Compose settings changed. Certificates stay in caddy_data.
set -euo pipefail
FILES=(Caddyfile compose.yaml healthwatch.sh)

if [[ "${1:-}" != --* ]]; then
  IP=${1:?usage: apply-config.sh <static-ip> [ssh-key]}
  KEY=${2:-$HOME/.ssh/tracelens-lightsail}
  cd "$(dirname "$0")"
  ssh -i "$KEY" -o ConnectTimeout=15 "ubuntu@$IP" 'mkdir -p /opt/tracelens/staged'
  scp -q -i "$KEY" "${FILES[@]}" apply-config.sh "ubuntu@$IP:/opt/tracelens/staged/"
  exec ssh -i "$KEY" "ubuntu@$IP" 'install -m 755 /opt/tracelens/staged/apply-config.sh /opt/tracelens/apply-config.sh && /opt/tracelens/apply-config.sh --apply'
fi

DIR=${TRACELENS_DIR:-/opt/tracelens}
cd "$DIR"
setting() { grep -E "^$1=" .env | cut -d= -f2- || true; }
SITE=$(setting TRACELENS_SITE_ADDRESS); PORT=$(setting TRACELENS_HTTPS_BIND); PORT=${PORT##*:}
code() {  # HTTP status of a public path, over HTTPS with full certificate validation
  curl -sS --max-time 15 --connect-to "$SITE:443:127.0.0.1:${PORT:-443}" -o /dev/null -w '%{http_code}' "https://$SITE$1" 2>/dev/null || true
}
expect() {  # expect <status> <path>: retries for up to 30 s
  local got i
  for i in $(seq 1 15); do got=$(code "$2"); [ "$got" = "$1" ] && { echo "  ok    $2 $got"; return 0; }; sleep 2; done
  echo "  FAIL  $2 returned $got, expected $1"; return 1
}
expect_careeros() {  # only while the given Caddyfile routes to CareerOS, so it can also be detached
  grep -q 'reverse_proxy careeros:3000' "$1" || { echo "  skip  /careeros/ (not routed)"; return 0; }
  expect 200 /careeros/ && expect 200 /careeros/api/ready
}
tracelens_ready() {  # the path depends on the layout: before 2026-12-21 TraceLens was at /
  if grep -q 'handle_path /tracelens/\*' Caddyfile; then echo /tracelens/api/ready; else echo /api/ready; fi
}
install_files() {  # write in place: the Caddyfile is a single-file bind mount, so its inode must not change
  local f; for f in "${FILES[@]}"; do cat "$1/$f" > "$f"; done; chmod 755 healthwatch.sh
}
restart() { docker compose up -d --wait --wait-timeout 180 tracelens && docker compose restart caddy; }
log() { echo "$(date -u +%FT%TZ) $*" | tee -a releases.log; }

rollback() {
  local backup=$1
  echo "Rolling back to $backup"
  touch .maintenance; trap 'rm -f .maintenance' EXIT
  install_files "$backup"; restart
  { expect 200 "$(tracelens_ready)" && expect_careeros Caddyfile; } \
    || { log "config rolled back to $backup, but CHECKS FAILED"; return 1; }
  log "config rolled back to $backup"
}

case $1 in
  --rollback) rollback "${2:?usage: apply-config.sh --rollback <backup-directory>}" ;;
  --apply)
    echo "Before:"; expect 200 "$(tracelens_ready)"; expect_careeros Caddyfile
    docker run --rm -e TRACELENS_SITE_ADDRESS="$SITE" -e TRACELENS_ACME_CA=https://acme-v02.api.letsencrypt.org/directory \
      -v "$DIR/staged/Caddyfile:/etc/caddy/Caddyfile:ro" caddy:2.11.9-alpine \
      caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/tmp/caddy-validate.log 2>&1 \
      || { tail -5 /tmp/caddy-validate.log; echo "Invalid Caddyfile: nothing changed."; exit 1; }
    docker compose -f staged/compose.yaml --project-directory "$DIR" config -q || { echo "Invalid compose.yaml: nothing changed."; exit 1; }
    BACKUP=$DIR/backups/$(date -u +%Y%m%dT%H%M%SZ); mkdir -p "$BACKUP"; cp -p "${FILES[@]}" "$BACKUP/"
    echo "Valid. Backup: $BACKUP"
    # The watchdogs run every 5 minutes and would email about the restart: start just after a run.
    if [ -z "${NO_WAIT:-}" ]; then
      while m=$(( 10#$(date +%M) % 5 )); [ "$m" -eq 0 ] || [ "$m" -ge 3 ]; do sleep 5; done
    fi
    touch .maintenance; trap 'rm -f .maintenance' EXIT
    if install_files staged && restart && echo "After:" && expect 302 / && expect 200 /tracelens/ \
        && expect 200 /tracelens/api/ready && expect_careeros Caddyfile; then
      log "config applied (backup: $BACKUP)"
    else
      rollback "$BACKUP"; exit 1
    fi ;;
  *) echo "unknown option $1" >&2; exit 2 ;;
esac
