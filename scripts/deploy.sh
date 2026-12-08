#!/usr/bin/env bash
# Rolling, zero-downtime deploy of one image tag.
# Usage: scripts/deploy.sh <tag>      (needs DB_PASSWORD in the environment)
# Exit 0 = deployed. Non-zero = failed; the previous tag has been put back.
set -uo pipefail

DEPLOY_DIR="${DEPLOY_DIR:-/opt/taskpulse}"
REGISTRY="${REGISTRY:-127.0.0.1:5000}"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GATE_SECONDS=60
DRAIN_SECONDS=3
TAG="${1:-}"

log() { echo "[deploy $(date +%T)] $*"; }
die() { echo "ERROR: $*" >&2; exit 2; }

# ---- refuse bad input before touching anything ----
[ -n "$TAG" ] || die "usage: deploy.sh <tag>"
[ "$TAG" != "latest" ] || die "refusing to deploy 'latest': use an exact version tag"
[[ "$TAG" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || die "invalid tag: $TAG"
: "${DB_PASSWORD:?DB_PASSWORD is not set (it comes from the Jenkins credentials store)}"

export REGISTRY DB_PASSWORD
export DB_NAME="${DB_NAME:-taskpulse}" DB_USER="${DB_USER:-taskpulse}"
export APP_VERSION="$TAG"
IMAGE="$REGISTRY/taskpulse:$TAG"

mkdir -p "$DEPLOY_DIR/.deploy" "$DEPLOY_DIR/deploy-notes" "$DEPLOY_DIR/nginx/upstream.d" "$DEPLOY_DIR/scripts" \
  || die "cannot write to $DEPLOY_DIR (user must be in group taskpulse, directory must be group-writable)"
[ -f "$DEPLOY_DIR/certs/taskpulse.crt" ] || die "certificate missing in $DEPLOY_DIR/certs (one-time setup)"

# ---- deploy note: always written, whatever happens ----
START=$(date +%s)
WHO="${BUILD_TAG:-manual ($(id -un))}"
WHEN="$(date -u '+%Y-%m-%d %H:%M:%S UTC')"
PREVIOUS=""
RESULT="FAILED"
CAUSE=""
TOUCHED=()

write_note() {
  local secs=$(( $(date +%s) - START ))
  {
    echo "## Deploy of $TAG"
    echo "- who: $WHO"
    echo "- when: $WHEN"
    echo "- previous tag: ${PREVIOUS:-none (initial deploy)}"
    echo "- result: $RESULT"
    echo "- duration: ${secs}s"
    if [ -n "$CAUSE" ]; then echo "- cause: $CAUSE"; fi
    echo
  } >> "$DEPLOY_DIR/deploy-notes/$TAG.md"
}
trap write_note EXIT

# ---- helpers ----
dc() { docker compose -p taskpulse --project-directory "$DEPLOY_DIR" -f "$DEPLOY_DIR/compose.yaml" "$@"; }
cid() { docker inspect --format '{{.Id}}' "taskpulse-$1-1" 2>/dev/null; }

nginx_reload() {
  docker inspect taskpulse-nginx-1 > /dev/null 2>&1 || return 0
  docker exec taskpulse-nginx-1 nginx -t > /dev/null 2>&1 \
    && docker exec taskpulse-nginx-1 nginx -s reload > /dev/null 2>&1
}

# rewrite the server list nginx uses, then reload nginx
set_servers() {
  local f="$DEPLOY_DIR/nginx/upstream.d/servers.conf" r
  : > "$f"
  for r in "$@"; do echo "server $r:5000;" >> "$f"; done
  nginx_reload
}

healthy() { [ "$(docker inspect --format '{{.State.Health.Status}}' "taskpulse-$1-1" 2>/dev/null)" = "healthy" ]; }

# healthy within GATE_SECONDS, and still healthy a few seconds later
wait_healthy() {
  local end=$(( $(date +%s) + GATE_SECONDS ))
  while [ "$(date +%s)" -lt "$end" ]; do
    if healthy "$1"; then
      sleep 8
      healthy "$1" && return 0
      return 1
    fi
    sleep 2
  done
  return 1
}

current_tag() {
  docker inspect --format '{{.Config.Image}}' taskpulse-api-a-1 2>/dev/null | sed 's/.*://'
}

fail() { CAUSE="$1"; echo "ERROR: $1" >&2; }

# put the previous tag back on both replicas
undo() {
  if [ -z "$PREVIOUS" ]; then log "no previous tag, nothing to put back"; return 1; fi
  log "putting $PREVIOUS back"
  export APP_VERSION="$PREVIOUS"
  dc up -d --no-deps --force-recreate api-a api-b || return 1
  wait_healthy api-a && wait_healthy api-b || return 1
  set_servers api-a api-b
}

# ---- copy config from the repo to the deploy folder ----
cp "$SRC_DIR/compose.yaml" "$DEPLOY_DIR/compose.yaml"
cp "$SRC_DIR/nginx/nginx.conf" "$DEPLOY_DIR/nginx/nginx.conf"
[ -f "$DEPLOY_DIR/nginx/upstream.d/servers.conf" ] || cp "$SRC_DIR/nginx/upstream.d/servers.conf" "$DEPLOY_DIR/nginx/upstream.d/"

# ---- remember what runs now ----
PREVIOUS="$(current_tag)"
[ -n "$PREVIOUS" ] && echo "$PREVIOUS" > "$DEPLOY_DIR/.deploy/previous_tag"

# ---- pull the new tag, stop at once if missing ----
log "pulling $IMAGE"
docker pull "$IMAGE" > /dev/null 2>&1 || { fail "image $IMAGE not found in registry"; exit 1; }

# ---- first deploy: nothing running yet ----
if [ -z "$PREVIOUS" ]; then
  log "initial deploy"
  set_servers api-a api-b
  if dc up -d && wait_healthy api-a && wait_healthy api-b; then
    nginx_reload
    RESULT="SUCCESS (initial deploy of $TAG)"
    exit 0
  fi
  fail "initial deploy did not become healthy"
  exit 1
fi

# ---- rolling update: one replica at a time ----
for pair in "api-a api-b" "api-b api-a"; do
  set -- $pair
  log "updating $1 (traffic goes to $2 only)"
  set_servers "$2"
  sleep "$DRAIN_SECONDS"
  if ! dc up -d --no-deps --force-recreate "$1" || ! wait_healthy "$1"; then
    fail "$1 did not stay healthy with $TAG within ${GATE_SECONDS}s"
    if undo; then CAUSE="$CAUSE; $PREVIOUS put back"; else CAUSE="$CAUSE; rollback also failed"; fi
    exit 1
  fi
  set_servers api-a api-b
done

RESULT="SUCCESS (api-a and api-b now run $TAG)"
log "$RESULT"
exit 0
