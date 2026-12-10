#!/usr/bin/env bash
# Health of the vantage6 hospital nodes of this VM (testbed v6-h3, v6-h4): one line per node (OK, DISCONNECTED or
# DOWN, with the node image, the server and the last task). Exit 0 = every node running and connected.
# Usage: bash deploy/vantage6-vm/status.sh
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -uo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/deploy/topology.env"
. "$REPO/deploy/versions.env"
. "$REPO/deploy/vantage6-vm/common.sh"
ok=0
mode="$(cat "$V6_NODE_RT/node-mode" 2>/dev/null || echo '?')"
for s in $V6_BASE_SITES; do
  cfg="$HOME/.config/vantage6/node/$s.yaml"
  server="$(grep -E '^(server_url|port):' "$cfg" 2>/dev/null | awk '{print $2}' | paste -sd: -)"
  if ! node_running "$s"; then
    echo "$s  DOWN  container vantage6-$s-user not running ($mode, $server)"; ok=1
    if ! site_has_data "$s"; then echo "      $(no_data_hint "$s")"
    elif [ ! -f "$cfg" ]; then echo "      no node config: run deploy/vantage6-vm/install.sh"
    else echo "      start it: bash deploy/vantage6-vm/start.sh"; fi
    continue
  fi
  image="$(docker inspect --format '{{.Config.Image}}' "vantage6-$s-user")"
  if node_connected "$s"; then echo "$s  OK    connected  $image -> $server ($mode)"
  else echo "$s  DISCONNECTED  $image -> $server"; ok=1
       echo "      see why: docker logs --tail 30 vantage6-$s-user"; fi
  task="$(node_last_task "$s")"
  [ -n "$task" ] && echo "      $task"
done
exit $ok
