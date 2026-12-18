#!/usr/bin/env bash
# Votes non-stop while a rolling update runs and counts the votes that fail.
# Run it in a second terminal before "make deploy", stop it with Ctrl+C when the
# rollout is done. Expected result with maxUnavailable: 0 -> 0 failed.
#
#   ./scripts/rollout-check.sh                         # http://vote.localhost (k3d)
#   ./scripts/rollout-check.sh http://localhost:8080   # any other vote URL
#
# Always votes as the same test voter (cookie), so it changes one vote instead of
# adding thousands to the results.
set -u

URL="${1:-http://vote.localhost}"
ok=0; failed=0; seen=" "
start=$(date +%s)

summary() {
  echo
  echo "Votes sent: $((ok + failed))   ok: $ok   failed: $failed   ($(( $(date +%s) - start )) s)"
  exit 0
}
trap summary INT TERM HUP

echo "Voting at $URL every 0.1 s. Ctrl+C to stop."
while true; do
  body=$(curl -s -m 2 -w '\n%{http_code}' -b "voter_id=rollout-check" -d vote=a "$URL/") || true
  code=$(printf '%s' "$body" | tail -n1)
  if [ "$code" = "200" ]; then
    ok=$((ok + 1))
    # The page footer says which pod answered. Print each pod the first time it
    # answers: during a rollout you see the new pods take over.
    pod=$(printf '%s' "$body" | sed -n 's/.*Served by \([^<]*\)<.*/\1/p')
    if [ -n "$pod" ] && [[ "$seen" != *" $pod "* ]]; then
      echo "$(date +%T)  new pod answering: $pod"
      seen="$seen$pod "
    fi
  else
    failed=$((failed + 1))
    echo "$(date +%T)  FAILED (HTTP ${code:-none})"
  fi
  sleep 0.1
done
