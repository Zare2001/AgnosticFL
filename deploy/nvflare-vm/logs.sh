#!/usr/bin/env bash
# Show an NVFlare hospital client's log (the client process; training output is in the job logs).
#   bash deploy/nvflare-vm/logs.sh                 # the last 20 lines of every base site's log
#   bash deploy/nvflare-vm/logs.sh <site> [-f]     # the last 50 lines of one site; -f: keep following
#   bash deploy/nvflare-vm/logs.sh watchdog        # the cron watchdog's log
# <site> is any site with a kit on this machine (nvf-h1, nvf-h2, nvf-h7, ...). For one site it also
# names the log of the site's newest job (<site>/<job id>/log.txt), where the training prints.
# FLHUB_LOG_LINES=<n> changes the number of lines.
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/common.sh"
site="${1:-}"; follow="${2:-}"
if [ -z "$site" ]; then
  for s in $NVF_SITES; do
    echo "== $s: $NVF_SITES_DIR/$s/log.txt"
    tail -n "${FLHUB_LOG_LINES:-20}" "$NVF_SITES_DIR/$s/log.txt" 2>/dev/null || echo "(no log yet)"
  done
  exit 0
fi
case "$follow" in ""|-f) ;; *) echo "usage: logs.sh [<site>|watchdog] [-f]" >&2; exit 2 ;; esac
if [ "$site" = watchdog ]; then
  log="$NVF_SITES_DIR/watchdog.log"
else
  [ -d "$NVF_SITES_DIR/$site/startup" ] || { echo "logs: no site '$site' in $NVF_SITES_DIR; $(nvf_kit_hint "$site")" >&2; exit 2; }
  log="$NVF_SITES_DIR/$site/log.txt"
  job=$(ls -t "$NVF_SITES_DIR/$site"/*-*-*-*-*/log.txt 2>/dev/null | head -1 || true)
  [ -z "$job" ] || echo "== newest job log: $job" >&2
fi
[ -f "$log" ] || { echo "logs: no log $log yet (bash deploy/nvflare-vm/start.sh)" >&2; exit 1; }
# shellcheck disable=SC2086
exec tail -n "${FLHUB_LOG_LINES:-50}" $follow "$log"
