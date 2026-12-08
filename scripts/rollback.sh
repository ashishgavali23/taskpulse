#!/usr/bin/env bash
# One-command rollback: redeploys the tag saved in .deploy/previous_tag through the same health gate.
# Needs DB_PASSWORD in the environment, like deploy.sh.
set -euo pipefail
DEPLOY_DIR="${DEPLOY_DIR:-/opt/taskpulse}"
file="$DEPLOY_DIR/.deploy/previous_tag"
[ -s "$file" ] || { echo "ERROR: no previous tag recorded in $file" >&2; exit 2; }
prev="$(cat "$file")"
echo "Rolling back to $prev"
exec "$(dirname "${BASH_SOURCE[0]}")/deploy.sh" "$prev"
