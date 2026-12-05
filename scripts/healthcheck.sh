#!/usr/bin/env bash
# Calls the TaskPulse health endpoint and appends one line to the health log.
# Exit code: 0 when /health returns 200, 1 otherwise.
URL="https://taskpulse.local/health"
LOG="/opt/taskpulse/logs/health.log"

code="$(/usr/bin/curl -sk -o /dev/null -m 5 -w '%{http_code}' "$URL")"
code="${code:-000}"
ts="$(/usr/bin/date '+%Y-%m-%d %H:%M:%S')"

if [ "$code" = "200" ]; then
  echo "$ts OK   http=$code $URL" >> "$LOG"
  exit 0
else
  echo "$ts FAIL http=$code $URL" >> "$LOG"
  exit 1
fi
