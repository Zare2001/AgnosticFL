#!/usr/bin/env bash
# Stop both hospital SuperNodes (idempotent), including their SuperExec/ClientApp children.
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
. "$(dirname "$0")/common.sh"
rm -f "$RUNTIME/nodes.enabled"   # keeps the watchdog cron entry from restarting them

for entry in $NODES; do
  stop_site "${entry%%:*}"
done
