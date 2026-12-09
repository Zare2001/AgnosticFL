#!/usr/bin/env bash
# Stop the hub core. --all also stops the registry.
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
. "$(dirname "$0")/common.sh"
sudo systemctl stop "$HUB_UNIT" || true
[ "${1:-}" = "--all" ] && docker stop "$REGISTRY_NAME" >/dev/null || true
echo "stopped"
