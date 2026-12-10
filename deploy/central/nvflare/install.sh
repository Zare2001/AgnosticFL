#!/usr/bin/env bash
# Installs the NVFlare side of the hub on the central VM (idempotent):
# venv with pinned versions + flhub_core + hub package, provisioning, relay job folder.
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/common.sh"

command -v uv >/dev/null || { echo "install: uv is not installed. Install it with: curl -LsSf https://astral.sh/uv/install.sh | sh && source \$HOME/.local/bin/env" >&2; exit 1; }
[ -x "$NVF_VENV/bin/python" ] || uv venv -q --python "$PYTHON_VERSION" "$NVF_VENV"
PY="$NVF_VENV/bin/python"
# torch first from the CPU index (flhub_core depends on it), then the rest from PyPI
uv pip install -q --python "$PY" "torch==${TORCH_VERSION}+cpu" --index-url "$TORCH_INDEX_URL"
uv pip install -q --python "$PY" "nvflare==$NVFLARE_VERSION" "numpy==$NUMPY_VERSION" \
  "safetensors==$SAFETENSORS_VERSION" -e "$REPO/flhub_core" -e "$REPO"
echo "install: venv $NVF_VENV: $("$PY" -c 'import nvflare, torch; print("nvflare", nvflare.__version__, "torch", torch.__version__)')"

bash "$HERE/provision.sh"

mkdir -p "$NVF_JOBS" "$NVF_LOGS"
rm -rf "${NVF_JOBS:?}/flhub-relay"
# min_clients 1: the relay job runs with whichever sites are connected;
# the adapter delays its submission until the base sites are connected or a grace period passed.
job_dir=$("$PY" -m adapters.nvflare.job --out "$NVF_JOBS" --hub-url "$NVF_HUB_URL" \
  --adapter-url "http://127.0.0.1:$NVF_ADAPTER_PORT" --min-clients 1)
echo "install: relay job folder $job_dir"
echo "install: OK"
