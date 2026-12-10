#!/usr/bin/env bash
# Install the Flower hospital side on the flower VM (idempotent): venv with torch (CPU),
# flwr and flhub_core, plus the benchmark data partitions of the sites in ~/flhub-data.
# flhub_core is a fixed copy of $FLHUB_CORE_REF (default stage1-final = 0.1.0), not an editable
# link to this checkout: a git pull must not change hospital code. Newer flhub_core versions
# reach the hospitals inside the FAB (the ClientApp's dir comes first on sys.path).
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
. "$(dirname "$0")/common.sh"

command -v uv >/dev/null || { echo "install: uv not found. Install it first:" \
    "curl -LsSf https://astral.sh/uv/install.sh | sh   (then open a new shell)" >&2; exit 1; }
core_ref="${FLHUB_CORE_REF:-stage1-final}"
git -C "$REPO" rev-parse -q --verify "$core_ref^{commit}" >/dev/null || { echo "install: git ref" \
    "'$core_ref' (FLHUB_CORE_REF) not in this checkout. Fetch the tags: git -C $REPO fetch --tags" >&2; exit 1; }

[ -x "$VENV/bin/python" ] || uv venv --python "$PYTHON_VERSION" "$VENV"
uv pip install --python "$VENV/bin/python" "torch==${TORCH_VERSION}+cpu" --index-url "$TORCH_INDEX_URL"
core_src="$(mktemp -d)"
git -C "$REPO" archive "$core_ref" flhub_core | tar -x -C "$core_src"
uv pip install --python "$VENV/bin/python" --reinstall-package flhub-core "flwr==$FLWR_VERSION" \
    "numpy==$NUMPY_VERSION" "safetensors==$SAFETENSORS_VERSION" "$core_src/flhub_core"
rm -rf "$core_src"
mkdir -p "$RUNTIME/logs" "$RUNTIME/run"
bench=()
for site in $(known_sites); do
  [[ "$site" =~ $SITE_RULE ]] || { echo "install: site '$site': a site name has lowercase letters, digits and hyphens only ($SITE_RULE)" >&2; exit 2; }
  if is_benchmark_site "$site"; then bench+=("$site"); else echo "$site: $(data_hint "$site")"; fi
done
[ "${#bench[@]}" = 0 ] || "$VENV/bin/python" -m flhub_core.data materialize --sites "${bench[@]}" --out "$DATA_DIR"
"$VENV/bin/python" -c "import flwr, torch, flhub_core; print('flwr', flwr.__version__, \
'torch', torch.__version__, 'flhub_core', flhub_core.code_version())"
# Watchdog: re-run start.sh every minute while the nodes are enabled (start.sh enables, stop.sh
# disables), with the SuperLink address they were started with. start.sh is idempotent.
CRON="* * * * * [ -f $RUNTIME/nodes.enabled ] && FLHUB_SUPERLINK=\"\$(cat $RUNTIME/nodes.enabled)\" \
FLHUB_WATCHDOG=1 flock -n -o $RUNTIME/watchdog.lock bash $REPO/deploy/flower-vm/start.sh >> $RUNTIME/logs/watchdog.log 2>&1"
others="$(crontab -l 2>/dev/null | grep -v 'deploy/flower-vm/start.sh' || true)"
others="$others
$(crontab -l 2>/dev/null | grep 'deploy/flower-vm/start.sh' | grep -F 'FLHUB_FLOWER_RUNTIME=' || true)"  # lines of experiments/extra.sh
printf '%s\n%s\n' "$others" "$CRON" | sed '/^$/d' | crontab -
echo "install OK (venv $VENV, data $DATA_DIR, watchdog cron entry installed)"
if [ "$FLOWER_TLS" = 1 ]; then
  for site in $(known_sites); do
    [ -f "$KEY_DIR/$site" ] || echo "next: bash deploy/flower-vm/keygen.sh $site   (then central registers $site.pub)"
  done
fi
echo "next: bash deploy/flower-vm/start.sh, then bash deploy/flower-vm/status.sh"
