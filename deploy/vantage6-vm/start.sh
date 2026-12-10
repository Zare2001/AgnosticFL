#!/usr/bin/env bash
# Start the vantage6 nodes of this VM (topology.env; testbed v6-h3, v6-h4) and wait until all are
# connected to the server. Idempotent: running nodes are left alone. Needs install.sh first.
# Also marks the nodes as enabled for the watchdog cron entry (install.sh) that re-runs this
# script every minute, so a node that exits (Docker restart, crash) comes back; stop.sh clears it.
# Usage: bash deploy/vantage6-vm/start.sh
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/deploy/topology.env"
. "$REPO/deploy/versions.env"
. "$REPO/deploy/vantage6-vm/common.sh"
log() { echo "[v6-vm-start] $*"; }
[ -d "$V6_NODE_RT" ] || { echo "not installed yet: run deploy/vantage6-vm/install.sh" >&2; exit 1; }
touch "$V6_NODE_RT/nodes.enabled"
for s in $V6_BASE_SITES; do
  [ -f "$HOME/.config/vantage6/node/$s.yaml" ] || { echo "no node config for $s: run deploy/vantage6-vm/install.sh" >&2; exit 1; }
  site_has_data "$s" || { no_data_hint "$s" >&2; exit 1; }
  if node_start "$s"; then log "started node $s"; fi
done
for s in $V6_BASE_SITES; do
  wait_connected "$s"
  log "node $s connected"
done
