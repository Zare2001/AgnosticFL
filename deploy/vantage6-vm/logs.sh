#!/usr/bin/env bash
# Show a vantage6 node's log (the output of the node container; lines with the API key are left out).
#   bash deploy/vantage6-vm/logs.sh                 # the last 20 lines of every base site's log
#   bash deploy/vantage6-vm/logs.sh <site> [-f]     # the last 50 lines of one node; -f: keep following
#   bash deploy/vantage6-vm/logs.sh watchdog        # the cron watchdog's log
# <site> is any node name on this machine (v6-h3, v6-h4, v6-h9, isl-h3, ...).
# FLHUB_LOG_LINES=<n> changes the number of lines.
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/deploy/topology.env"
. "$REPO/deploy/versions.env"
. "$REPO/deploy/vantage6-vm/common.sh"
site="${1:-}"; follow="${2:-}"
node_log() {  # node_log NODE LINES [-f]
  node_running "$1" || { echo "(node $1 is not running: bash deploy/vantage6-vm/start.sh)"; return 1; }
  # shellcheck disable=SC2086
  docker logs --tail "$2" ${3:-} "vantage6-$1-user" 2>&1 | grep --line-buffered -v -i api_key || true
}
if [ -z "$site" ]; then
  for s in $V6_BASE_SITES; do
    echo "== $s: docker logs vantage6-$s-user"
    node_log "$s" "${FLHUB_LOG_LINES:-20}" || true
  done
  exit 0
fi
case "$follow" in ""|-f) ;; *) echo "usage: logs.sh [<site>|watchdog] [-f]" >&2; exit 2 ;; esac
if [ "$site" = watchdog ]; then
  log="$V6_NODE_RT/watchdog.log"
  [ -f "$log" ] || { echo "logs: no log $log yet (bash deploy/vantage6-vm/install.sh)" >&2; exit 1; }
  # shellcheck disable=SC2086
  exec tail -n "${FLHUB_LOG_LINES:-50}" $follow "$log"
fi
node_log "$site" "${FLHUB_LOG_LINES:-50}" "$follow"
