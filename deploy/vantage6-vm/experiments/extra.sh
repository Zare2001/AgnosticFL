#!/usr/bin/env bash
# E5 extra hospitals v6-h9/v6-h10 on the vantage6 VM: standard vantage6 nodes like v6-h3/v6-h4,
# with only their organamnist-iid12 data. Keys: make_key.sh v6-h9 / v6-h10 (the hospital's own).
# They run only during E5 (the 12-site run); registered but offline they block nothing
# (flhub/0.2 readiness per run).
#   install                node configs from the hospitals' own keys (make_key.sh v6-h9 / v6-h10)
#   start                  start both nodes, wait until connected, add their watchdog cron entry
#   stop                   stop both nodes and remove their watchdog cron entry
#   status                 exit 0 = both running and connected
# Usage: bash deploy/vantage6-vm/experiments/extra.sh install | start | stop | status
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../../.." && pwd)"
. "$REPO/deploy/topology.env"
. "$REPO/deploy/versions.env"
. "$REPO/deploy/vantage6-vm/common.sh"
SITES="$V6_EXTRA_SITES"
RT="$V6_NODE_RT"
DATA_VENV="$HOME/venvs/flhub-data"
CRON_MARK='deploy/vantage6-vm/experiments/extra.sh start'
CRON="* * * * * [ -f $RT/extra-nodes.enabled ] && flock -n $RT/watchdog-extra.lock bash $REPO/deploy/vantage6-vm/experiments/extra.sh start >> $RT/watchdog-extra.log 2>&1"
log() { echo "[v6-vm-extra] $*"; }

case "${1:-}" in
  install)
    PYTHONPATH="$REPO/flhub_core/src" "$DATA_VENV/bin/python" -m flhub_core.data materialize --out "$V6_DATA_DIR" \
      --variants organamnist-iid12 --sites $SITES --manifests "$REPO/configs/stage2/partitions" | sed 's/^/[v6-vm-extra] data /'
    allowed="$(allowed_images "$FLHUB_CENTRAL_IP:$REGISTRY_PORT")"
    for s in $SITES; do
      key="$(site_key "$s")" || exit 1
      render_node_config "$s" "$s" "$key" "http://$FLHUB_CENTRAL_IP" "$allowed"
      log "node config ~/.config/vantage6/node/$s.yaml ($(node_databases "$s" | grep -c label) database, key $(key_source "$s"))"
    done
    ;;
  start)
    touch "$RT/extra-nodes.enabled"
    for s in $SITES; do
      [ -f "$HOME/.config/vantage6/node/$s.yaml" ] || { echo "no node config for $s: run extra.sh install" >&2; exit 1; }
      if node_start "$s"; then log "started node $s"; fi
    done
    for s in $SITES; do wait_connected "$s"; log "node $s connected"; done
    [ "$(cron_count "$CRON_MARK")" != 0 ] || cron_set "$CRON_MARK" "$CRON"
    ;;
  stop)
    rm -f "$RT/extra-nodes.enabled"
    cron_set "$CRON_MARK"
    for s in $SITES; do
      if node_stop "$s"; then log "stopped node $s"; fi
    done
    log "extra nodes stopped, watchdog entry removed"
    ;;
  status)
    ok=0
    for s in $SITES; do
      if ! node_running "$s"; then echo "$s  DOWN"; ok=1; continue; fi
      if node_connected "$s"; then echo "$s  OK    connected"; else echo "$s  DISCONNECTED"; ok=1; fi
    done
    echo "watchdog entry: $(cron_count "$CRON_MARK")"
    exit $ok
    ;;
  *) echo "usage: $0 install | start | stop | status   (--help for details)" >&2; exit 2 ;;
esac
