#!/usr/bin/env bash
# Keep one hospital SuperNode running (started by start.sh; stop with stop.sh).
# A SuperNode exits by design when the SuperLink no longer knows its node id (for example a
# SuperLink restarted with fresh state answers UNAUTHENTICATED); this loop starts it again.
#   usage: supernode.sh <site_id> <local runtime port>
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -u
. "$(dirname "$0")/common.sh"
site="$1"; port="$2"; child=""; stopping=0
mkdir -p "$RUNTIME/$site" && cd "$RUNTIME/$site"   # neutral cwd: nothing from the repo on sys.path
trap 'stopping=1; [ -n "$child" ] && kill "$child" 2>/dev/null' TERM INT

while [ "$stopping" = 0 ]; do
  supernode_tls_args "$site"
  FLWR_HOME="$RUNTIME/$site" flower-supernode "${CONN_ARGS[@]}" --superlink "$SUPERLINK" --port "$port" \
      --node-config "site-id='$site' data-path='$DATA_DIR/$site.csv'" &
  child=$!
  wait "$child"; rc=$?
  if [ "$stopping" = 1 ]; then wait "$child" 2>/dev/null; break; fi
  echo "$(date -u +%FT%TZ) flhub: supernode $site exited rc=$rc, restarting in 10 s"
  sleep 10 & wait $!
done
