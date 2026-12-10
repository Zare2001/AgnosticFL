#!/usr/bin/env bash
# E7 overhead vs native FedAvg (docs/results/stage2.md): per framework the native run
# (deploy/central/<fw>/native/run.sh) then the matching hub run, for C1 (cnn) and C2 (payload).
# No sims on central during the phase (HOLD_POST). The native finalize waits for the hub run (postproc).
#   nohup bash scripts/stage2/campaign_e7.sh [nvflare vantage6 flower] > ~/flhub-runtime/runs/stage2/logs/campaign_e7.log 2>&1 &
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -uo pipefail
cd "$(dirname "$0")/../.."
PY="${PY:-$HOME/venvs/hub/bin/python}"
RUNS="$HOME/flhub-runtime/runs/stage2"
echo "E7 phase $(date -u +%FT%TZ)" > "$RUNS/HOLD_POST"
trap 'rm -f "$RUNS/HOLD_POST"' EXIT
fws=("${@:-nvflare vantage6 flower}")
for fw in ${fws[@]}; do
  for c in cnn payload; do
    cfg="configs/stage2/e7/s2-e7-$fw-hub-$c.yaml"
    "$PY" scripts/stage2/run_final.py native "$fw" "$cfg" --hub-run "s2-e7-$fw-hub-$c" --name "s2-e7-$fw-native-$c" \
      || echo "FAILED native $fw $c"
    "$PY" scripts/stage2/run_final.py real "$cfg" || echo "FAILED hub $fw $c"
    if [ "$fw" = vantage6 ] && [ "$c" = payload ]; then  # delete by id first (purge.sh's listing stalls on big rows)
      ~/venvs/v6/bin/python scripts/stage2/v6_delete_tasks.py || true
      bash deploy/central/vantage6/purge.sh --vacuum || true
    fi
    [ "$c" = payload ] && [ -f "deploy/central/$fw/purge.sh" ] && [ "$fw" != vantage6 ] && bash "deploy/central/$fw/purge.sh" || true
  done
done
echo "campaign_e7 done $(date -u +%FT%TZ)"
