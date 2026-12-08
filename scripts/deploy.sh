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
health_status() { docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$1" 2>/dev/null; }

# wait until the replica's healthcheck says healthy (fail fast on unhealthy, give up after GATE_SECONDS)
wait_healthy() {
  local svc="$1" id status="" waited=0
  id="$(cid "$svc")"
  while [ "$waited" -lt "$GATE_SECONDS" ]; do
    status="$(health_status "$id")"
    case "$status" in
      healthy)
        log "[$svc] healthy after ${waited}s"
        return 0 ;;
      unhealthy)
        CAUSE="$svc became unhealthy after ${waited}s: $(docker logs --tail 30 "$id" 2>&1 | grep -E 'check failed|ERROR' | tail -1 | cut -c1-220)"
        return 1 ;;
    esac
    sleep 2
    waited=$((waited + 2))
  done
  CAUSE="$svc not healthy within ${GATE_SECONDS}s (last status: ${status:-unknown})"
  return 1
}

# write the nginx server list (one replica optionally "down"), test it, reload nginx
set_upstream() {
  local a="" b=""
  if [ "${1:-}" = "api-a" ]; then a=" down"; fi
  if [ "${1:-}" = "api-b" ]; then b=" down"; fi
  printf 'server api-a:5000%s;\nserver api-b:5000%s;\n' "$a" "$b" > "$DEPLOY_DIR/nginx/upstream.d/servers.conf"
  docker exec taskpulse-nginx-1 nginx -t > /dev/null 2>&1 && docker exec taskpulse-nginx-1 nginx -s reload > /dev/null 2>&1
}

# take one replica out of rotation, replace it, wait for health, put it back
update_replica() {
  local svc="$1" tag="$2"
  log "[$svc] out of rotation, updating to $tag"
  set_upstream "$svc" || { CAUSE="nginx rejected its config while draining $svc"; return 1; }
  sleep "$DRAIN_SECONDS"
  APP_VERSION="$tag" dc up -d --no-deps "$svc" > /dev/null || { CAUSE="docker compose could not start $svc with tag $tag"; return 1; }
  wait_healthy "$svc" || return 1
  # reloading nginx re-resolves the container names, so a new IP is picked up here
  set_upstream "" || { CAUSE="nginx rejected its config when putting $svc back"; return 1; }
  log "[$svc] back in rotation on $tag"
}

# put the previous tag back on every replica we touched (last touched first)
restore() {
  local saved="$CAUSE" i svc
  RESULT="FAILED (rolled back to $PREVIOUS)"
  for (( i=${#TOUCHED[@]}-1; i>=0; i-- )); do
    svc="${TOUCHED[$i]}"
    log "restoring $svc to $PREVIOUS"
    if ! update_replica "$svc" "$PREVIOUS"; then
      RESULT="FAILED (rollback of $svc also failed: manual action needed)"
      CAUSE="$saved; rollback problem: $CAUSE"
      return
    fi
  done
  CAUSE="$saved"
}

# ---- 1. remember what is running now ----
log "deploying $IMAGE (who: $WHO)"
if docker inspect taskpulse-api-a-1 > /dev/null 2>&1; then
  PREVIOUS="$(docker inspect --format '{{.Config.Image}}' taskpulse-api-a-1)"
  PREVIOUS="${PREVIOUS##*:}"
  echo "$PREVIOUS" > "$DEPLOY_DIR/.deploy/previous_tag"
  log "currently running: $PREVIOUS (saved to .deploy/previous_tag)"
else
  log "no running stack found: initial deploy"
fi

# ---- 2. pull; stop at once if the tag does not exist ----
log "pulling $IMAGE"
if ! docker pull "$IMAGE" > /dev/null; then
  RESULT="FAILED (nothing was changed)"
  CAUSE="image $IMAGE does not exist in the registry"
  log "ERROR: $CAUSE"
  exit 1
fi

# ---- 3. put the deploy files in place (skipped when run from /opt/taskpulse, e.g. rollback) ----
if [ "$SRC_DIR" != "$DEPLOY_DIR" ]; then
  cp "$SRC_DIR/compose.yaml" "$DEPLOY_DIR/compose.yaml"
  cp "$SRC_DIR/nginx/nginx.conf" "$DEPLOY_DIR/nginx/nginx.conf"
  cp "$SRC_DIR/scripts/deploy.sh" "$SRC_DIR/scripts/rollback.sh" "$SRC_DIR/scripts/smoke.sh" "$DEPLOY_DIR/scripts/"
  chmod 755 "$DEPLOY_DIR/scripts/deploy.sh" "$DEPLOY_DIR/scripts/rollback.sh" "$DEPLOY_DIR/scripts/smoke.sh"
fi
printf 'server api-a:5000;\nserver api-b:5000;\n' > "$DEPLOY_DIR/nginx/upstream.d/servers.conf"

# ---- 4a. initial deploy: bring up the whole stack ----
if [ -z "$PREVIOUS" ]; then
  log "starting the whole stack with $TAG"
  if dc up -d > /dev/null; then
    for svc in api-a api-b; do
      wait_healthy "$svc" || { RESULT="FAILED (initial deploy)"; log "ERROR: $CAUSE"; exit 1; }
    done
    RESULT="SUCCESS (initial deploy)"
    log "$RESULT"
    exit 0
  fi
  RESULT="FAILED (initial deploy)"
  CAUSE="docker compose up failed (a dependency did not become healthy)"
  log "ERROR: $CAUSE"
  exit 1
fi

# ---- 4b. rolling update: one replica at a time ----
dc up -d --no-deps db nginx > /dev/null || { CAUSE="could not start db and nginx"; log "ERROR: $CAUSE"; exit 1; }
if ! { docker exec taskpulse-nginx-1 nginx -t > /dev/null 2>&1 && docker exec taskpulse-nginx-1 nginx -s reload > /dev/null 2>&1; }; then
  CAUSE="nginx rejected the deployed configuration"
  log "ERROR: $CAUSE"
  exit 1
fi

for svc in api-a api-b; do
  TOUCHED+=("$svc")
  if ! update_replica "$svc" "$TAG"; then
    log "FAILED: $CAUSE"
    restore
    log "$RESULT"
    exit 1
  fi
done

RESULT="SUCCESS (api-a and api-b now run $TAG)"
log "$RESULT"
exit 0
