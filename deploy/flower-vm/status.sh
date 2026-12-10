#!/usr/bin/env bash
# Health of the hospital SuperNodes: process alive and a TCP connection to the SuperLink.
# Exit 0 only if every SuperNode is healthy. (Authoritative view: the adapter's discover.)
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -uo pipefail
. "$(dirname "$0")/common.sh"

ok=0
host="${SUPERLINK%:*}"; port="${SUPERLINK##*:}"
for entry in $NODES; do
  site="${entry%%:*}"
  pidf="$RUNTIME/run/supernode-$site.pid"
  if ! pid_alive "$pidf"; then
    hint=""; [ "$HINTS" = 1 ] && hint="; start: bash deploy/flower-vm/start.sh"
    has_data "$site" || hint="; no data: $(data_hint "$site")"
    echo "$site: DOWN (not running$hint)"; ok=1; continue
  fi
  pid="$(pgrep -P "$(cat "$pidf")" | head -1)"   # flower-supernode under supernode.sh
  if [ -z "$pid" ]; then
    echo "$site: DOWN (supernode.sh running, no flower-supernode child; restarting? see $(site_log "$site"))"; ok=1; continue
  fi
  if ss -tnp state established 2>/dev/null | grep "pid=$pid," | grep -q "$host\]*:$port"; then
    conn="connected to $SUPERLINK"
  else
    conn="NOT connected to $SUPERLINK (see $(site_log "$site"))"; ok=1
  fi
  node_id="$(grep -ao 'SuperNode ID: [0-9]*' "$(site_log "$site")" | tail -1)"
  echo "$site: running pid $pid, $conn, ${node_id:-no node id yet}"
done
if crontab -l 2>/dev/null | grep -q 'deploy/flower-vm/start.sh' && [ -f "$RUNTIME/nodes.enabled" ]; then
  echo "watchdog: enabled (cron, superlink $(cat "$RUNTIME/nodes.enabled"))"
else
  echo "watchdog: not active"
fi
[ "$ok" = 0 ] && echo "flower-vm: HEALTHY" || echo "flower-vm: UNHEALTHY"
exit "$ok"
