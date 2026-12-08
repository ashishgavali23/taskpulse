#!/usr/bin/env bash
# Live check through nginx: 10 requests must all report the expected version, answered by both replicas.
# Usage: scripts/smoke.sh <tag>
set -uo pipefail
TAG="${1:?usage: smoke.sh <tag>}"
fail=0
declare -A seen
for i in $(seq 10); do
  line="$(docker exec taskpulse-api-a-1 python -c "import json,ssl,urllib.request as u; r=u.urlopen('https://nginx/api/version', context=ssl._create_unverified_context(), timeout=3); d=json.load(r); print(d['version'], d['hostname'])" 2>&1 | tail -1)"
  version="${line%% *}"
  host="${line##* }"
  echo "request $i: $line"
  [ "$version" = "$TAG" ] || fail=1
  seen["$host"]=1
  sleep 0.3
done
echo "replicas that answered: ${#seen[@]}"
[ "${#seen[@]}" -ge 2 ] || fail=1
if [ "$fail" -eq 0 ]; then echo "smoke test OK: every response is version $TAG"; else echo "smoke test FAILED"; exit 1; fi
