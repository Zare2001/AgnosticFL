#!/usr/bin/env bash
# Install the hub and the shared training library into a virtual environment, with the pinned
# versions of deploy/versions.env (Python, CPU torch, numpy, safetensors, PyYAML) and pytest.
#
# Usage: bash scripts/setup.sh [--dev] [VENV_DIR]
#   VENV_DIR   where to create the environment (default: .venv in the repository)
#   --dev      also install pandas, for the complete unit-test set
#
# Needs uv (https://docs.astral.sh/uv/) and internet access to PyPI and download.pytorch.org.
# Safe to run again: an existing environment is kept and brought to the pinned versions.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEV=0
VENV="$REPO/.venv"
for arg in "$@"; do
  case "$arg" in
    -h|--help) sed -n '2,/^set -e/{/^set -e/!p}' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --dev) DEV=1 ;;
    -*) echo "setup.sh: unknown option $arg (see --help)" >&2; exit 2 ;;
    *) VENV="$arg" ;;
  esac
done

export PATH="$HOME/.local/bin:$PATH"
if ! command -v uv >/dev/null; then
  echo "setup.sh: uv is not installed. Install it with:" >&2
  echo "  curl -LsSf https://astral.sh/uv/install.sh | sh" >&2
  echo "then run this script again (https://docs.astral.sh/uv/)." >&2
  exit 1
fi

. "$REPO/deploy/versions.env"
PY="$VENV/bin/python"

echo "[1/3] Python $PYTHON_VERSION environment in $VENV"
[ -x "$PY" ] || uv venv --python "$PYTHON_VERSION" "$VENV"
echo "[2/3] torch $TORCH_VERSION (CPU build)"
uv pip install --python "$PY" "torch==${TORCH_VERSION}+cpu" --index-url "$TORCH_INDEX_URL"
echo "[3/3] numpy, safetensors, PyYAML, pytest, flhub_core and the hub"
extra=()
[ "$DEV" = 0 ] || extra+=(pandas)
uv pip install --python "$PY" "numpy==$NUMPY_VERSION" "safetensors==$SAFETENSORS_VERSION" \
  "pyyaml==$PYYAML_VERSION" pytest "${extra[@]}" -e "$REPO/flhub_core" -e "$REPO"

echo
echo "Installed. Next:"
echo "  . $VENV/bin/activate"
echo "  python -m flhub_core.selfcheck    # then continue with docs/getting-started.md"
