#!/usr/bin/env bash
# Stops NVFlare hospital clients: stop.sh [site ...] (default: the NVFlare sites of the topology).
# Uses the kit's own shutdown.fl mechanism (what startup/stop_fl.sh does, without its interactive
# prompt) and disables the watchdog for these sites only. Idempotent.
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/common.sh"
nvf_help "$@"
sites=("$@"); [ ${#sites[@]} -eq 0 ] && read -ra sites <<<"$NVF_SITES"
mkdir -p "$NVF_SITES_DIR"
exec 9>"$NVF_SITES_DIR/.start.lock"  # no watchdog start while we stop
flock -w 180 9 || { echo "stop: another start.sh/stop.sh holds the lock" >&2; exit 1; }

for site in "${sites[@]}"; do
  ws="$NVF_SITES_DIR/$site"
  rm -f "$ws/.enabled"
  if nvf_pid_alive "$ws/daemon_pid.fl"; then
    dpid=$(cat "$ws/daemon_pid.fl")
    touch "$ws/shutdown.fl"
    for _ in $(seq 1 40); do kill -0 "$dpid" 2>/dev/null || break; sleep 1; done
    kill -0 "$dpid" 2>/dev/null && { echo "stop: $site daemon still alive" >&2; exit 1; }
    echo "stop: $site stopped"
  else
    echo "stop: $site not running"
  fi
  # job processes (worker_process) that outlived the client process
  pkill -f "nvflare.private.fed.app.client.worker_process.*$ws/" 2>/dev/null || true
  rm -f "$ws/shutdown.fl"
done
nvf_watchdog_sync
echo "stop: OK"
