#!/usr/bin/env bash
# Stop the vantage6 nodes v6-h3 and v6-h4 (idempotent) and disable their watchdog, so that they
# stay down until the next start.sh.
# Usage: bash deploy/vantage6-vm/stop.sh
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/deploy/topology.env"
. "$REPO/deploy/versions.env"
. "$REPO/deploy/vantage6-vm/common.sh"
rm -f "$V6_NODE_RT/nodes.enabled"   # keeps the watchdog from restarting them
for s in $V6_BASE_SITES; do
  if node_stop "$s"; then echo "[v6-vm-stop] stopped node $s"; else echo "[v6-vm-stop] node $s was not running"; fi
done
