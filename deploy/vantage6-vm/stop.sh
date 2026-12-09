#!/usr/bin/env bash
# Stop the vantage6 nodes (idempotent). `v6 node stop` exits 1 on the root-owned log file
# (docs/design/decisions.md, ADR-005), so the node containers are stopped directly; they are
# started with auto-remove.
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
rm -f "$HOME/flhub-runtime/vantage6/nodes.enabled"   # keeps the watchdog from restarting them
for s in v6-h3 v6-h4; do
  ids="$(docker ps -q --filter "name=^vantage6-$s-user$")"
  if [ -n "$ids" ]; then docker stop $ids >/dev/null; echo "[v6-vm-stop] stopped node $s"; fi
done
