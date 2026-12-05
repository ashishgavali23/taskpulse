#!/usr/bin/env bash
# Sends about 10 requests per second and prints every response that is not 2xx.
# Usage: scripts/load.sh [URL] [SECONDS]
#   URL      default https://taskpulse.local/api/version
#   SECONDS  stop after this many seconds (default: run until Ctrl-C)
# Exit code is 0 when every request returned 2xx, 1 otherwise.
URL="${1:-https://taskpulse.local/api/version}"
DURATION="${2:-0}"
RESULTS="$(mktemp)"
START="$(date +%s)"

summary() {
  wait 2>/dev/null
  local total failed
  total=$(wc -l < "$RESULTS" | tr -d ' ')
  failed=$(grep -vc '^2' "$RESULTS" || true)
  rm -f "$RESULTS"
  echo "load summary: total=${total} failed=${failed}"
  [ "${failed:-0}" -eq 0 ]
  exit $?
}
trap summary INT TERM

echo "Sending ~10 requests/second to ${URL} (Ctrl-C to stop)"
while true; do
  (
    code="$(curl -sk -o /dev/null -m 2 -w '%{http_code}' "$URL")"
    code="${code:-000}"
    echo "$code" >> "$RESULTS"
    case "$code" in 2*) ;; *) echo "$(date +%T) non-2xx response: ${code}" ;; esac
  ) &
  sleep 0.1
  if [ "$DURATION" -gt 0 ] && [ $(( $(date +%s) - START )) -ge "$DURATION" ]; then
    summary
  fi
done
