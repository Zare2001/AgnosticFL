#!/usr/bin/env bash
# Start the hospital SuperNodes (standard flower-supernode) against the SuperLink (idempotent).
# The only hub-specific settings are the SuperLink address and the node config (site id, data file).
#   bash deploy/flower-vm/start.sh                              # central SuperLink
#   FLHUB_SUPERLINK=127.0.0.1:9092 bash deploy/flower-vm/start.sh   # island SuperLink
# Also enables the watchdog cron entry (install.sh), which re-runs this script every minute.
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
. "$(dirname "$0")/common.sh"
[ -x "$VENV/bin/flower-supernode" ] || { echo "start: no flower-supernode in $VENV: run bash deploy/flower-vm/install.sh first" >&2; exit 1; }
mkdir -p "$RUNTIME/logs" "$RUNTIME/run"
echo "$SUPERLINK" > "$RUNTIME/nodes.enabled"
quiet="${FLHUB_WATCHDOG:-0}"

for entry in $NODES; do
  site="${entry%%:*}"; port="${entry##*:}"
  pidf="$RUNTIME/run/supernode-$site.pid"
  if pid_alive "$pidf"; then
    [ "$quiet" = 1 ] || echo "$site: already running (pid $(cat "$pidf"))"
    continue
  fi
  # base file <site>.csv, or at least one provisioned data variant <variant>-<site>.csv next to it
  [[ "$site" =~ $SITE_RULE ]] || { echo "$site: a site name has lowercase letters, digits and hyphens only ($SITE_RULE)" >&2; exit 2; }
  has_data "$site" || { echo "$site: no data in $DATA_DIR (<site>.csv or <variant>-<site>.csv);" \
      "$(data_hint "$site")" >&2; exit 1; }
  if [ "$FLOWER_TLS" = 1 ]; then
    [ -f "$FLOWER_CA" ] || { echo "$site: FLOWER_TLS=1 but no CA certificate $FLOWER_CA (from central)" >&2; exit 1; }
    [ -f "$KEY_DIR/$site" ] || { echo "$site: FLOWER_TLS=1 but no key $KEY_DIR/$site (bash deploy/flower-vm/keygen.sh $site)" >&2; exit 1; }
  fi
  mkdir -p "$RUNTIME/$site"
  # supernode.sh runs the standard flower-supernode and restarts it if it ever exits.
  # One FLWR_HOME per SuperNode so the two nodes never unpack the same FAB concurrently.
  setsid nohup bash "$REPO/deploy/flower-vm/supernode.sh" "$site" "$port" \
      >> "$RUNTIME/logs/supernode-$site.log" 2>&1 < /dev/null &
  echo $! > "$pidf"
  echo "$(date -u +%FT%TZ) $site: started (pid $!, superlink $SUPERLINK, local runtime port $port, tls=$FLOWER_TLS)"
done
[ "$quiet" = 1 ] || [ "$HINTS" = 0 ] || echo "next: bash deploy/flower-vm/status.sh   (logs: $RUNTIME/logs/supernode-<site>.log)"
