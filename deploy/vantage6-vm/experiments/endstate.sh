#!/usr/bin/env bash
# End-state check of the vantage6 VM after the stage-2 experiments: no shaping, injection or
# throttling left, only the base nodes running. Prints each check and exits 0 only if all hold.
# No changes are made.
#   bash deploy/vantage6-vm/experiments/endstate.sh
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -uo pipefail
REPO="$(cd "$(dirname "$0")/../../.." && pwd)"
. "$REPO/deploy/topology.env"
. "$REPO/deploy/versions.env"
. "$REPO/deploy/vantage6-vm/common.sh"
IFACE="$(ip route get "$FLHUB_CENTRAL_IP" | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -1)"
fail=0
check() {  # check <label> <0|1> <detail>
  printf '%-34s %-4s %s\n' "$1" "$([ "$2" = 0 ] && echo OK || echo FAIL)" "$3"
  [ "$2" = 0 ] || fail=1
}
q="$(tc qdisc show dev "$IFACE" | head -1)"
check "tc qdisc ($IFACE)" "$(echo "$q" | grep -q '^qdisc fq_codel 0: root' && echo 0 || echo 1)" "$q"
t="$(systemctl list-units --all --plain --no-legend 'flhub-netem-revert-*' | wc -l)"
check "flhub-netem revert timers" "$([ "$t" = 0 ] && echo 0 || echo 1)" "$t units"
i="$(bash "$REPO/deploy/vantage6-vm/experiments/inject.sh" status | tr '\n' ' ')"
check "inject.sh" "$(echo "$i" | grep -q 'no injection armed' && echo 0 || echo 1)" "$i"
s="$(bash "$REPO/deploy/vantage6-vm/experiments/straggler.sh" status | tr '\n' ' ')"
check "straggler.sh" "$(echo "$s" | grep -q 'no straggler on' && echo 0 || echo 1)" "$s"
lim="$(for c in $(docker ps -q --filter label=vantage6-type=algorithm); do docker inspect --format '{{.Name}} {{.HostConfig.NanoCpus}}' "$c"; done | awk '$2 != 0' | wc -l)"
check "throttled algorithm containers" "$([ "$lim" = 0 ] && echo 0 || echo 1)" "$lim"
x="$(docker ps --format '{{.Names}}' | grep -cE "^vantage6-(${V6_EXTRA_SITES// /|})-user\$")"
check "extra nodes $V6_EXTRA_SITES" "$([ "$x" = 0 ] && echo 0 || echo 1)" "$x running"
c="$(crontab -l 2>/dev/null | grep -c 'deploy/vantage6-vm/experiments/extra.sh start')"
check "extra-site watchdog cron entry" "$([ "$c" = 0 ] && echo 0 || echo 1)" "$c entries"
o="$(docker ps --format '{{.Names}}' | grep -cE '^vantage6-(isl-|flhub-operator)')"
check "island / native nodes" "$([ "$o" = 0 ] && echo 0 || echo 1)" "$o running"
imgs="$(docker images --format '{{.Repository}}:{{.Tag}}' | sort | tr '\n' ' ')"
n="$(docker images --format '{{.Repository}}' | grep -c 'flhub/v6-train')"
check "v6-train images (current+prev)" "$([ "$n" -le 2 ] && echo 0 || echo 1)" "$imgs"
st="$(bash "$REPO/deploy/vantage6-vm/status.sh" 2>&1)"; rc=$?
check "base nodes $V6_BASE_SITES" "$rc" "$(echo "$st" | grep -E "^(${V6_BASE_SITES// /|}) " | awk '{print $1"="$2}' | tr '\n' ' ')"
w="$(crontab -l 2>/dev/null | grep -c 'deploy/vantage6-vm/start.sh')"
check "base watchdog cron entry" "$([ "$w" = 1 ] && echo 0 || echo 1)" "$w entry"
free_gb="$(df -BG --output=avail / | tail -1 | tr -dc 0-9)"
check "disk free >= 3 GB" "$([ "$free_gb" -ge 3 ] && echo 0 || echo 1)" "$(df -h / | awk 'NR == 2 {print $4 " free of " $2}')"
# anchored on the processes' own command lines, so a shell that merely mentions them does not count
p="$(pgrep -fc '^(/usr/bin/)?python3 \S*scripts/sysmon\.py run|^python3 \S*run_follow\.py|^bash \S*(inject|straggler)\.sh _' || true)"
check "experiment processes" "$([ "$p" = 0 ] && echo 0 || echo 1)" "$p (sysmon, follower, injectors)"
echo "end state: $([ "$fail" = 0 ] && echo CLEAN || echo NOT CLEAN)"
exit $fail
