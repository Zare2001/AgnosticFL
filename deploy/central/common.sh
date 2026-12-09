# Shared settings for the central hub scripts (sourced, not executed).
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
. "$REPO/deploy/versions.env"
. "$REPO/deploy/topology.env"
RUNTIME="${FLHUB_RUNTIME:-$HOME/flhub-runtime}"
HUB_VENV="${HUB_VENV:-$HOME/venvs/hub}"
HUB_UNIT=flhub-hubcore
REGISTRY_NAME=flhub-registry
export PATH="$HOME/.local/bin:$PATH"
ok()   { printf '  %-28s OK   %s\n' "$1" "${2:-}"; }
bad()  { printf '  %-28s FAIL %s\n' "$1" "${2:-}"; }
# Prerequisite checks: stop with the fix instead of a "command not found" in the middle of a script.
need_uv() {
  command -v uv >/dev/null 2>&1 && return
  echo "${0##*/}: uv is not installed. Install it with: curl -LsSf https://astral.sh/uv/install.sh | sh && source \$HOME/.local/bin/env" >&2; exit 1
}
need_docker() {
  if ! command -v docker >/dev/null 2>&1; then
    echo "${0##*/}: Docker is not installed. Install it with: sudo apt-get update && sudo apt-get install -y docker.io && sudo usermod -aG docker \$USER, then log out and in again" >&2; exit 1
  fi
  docker ps >/dev/null 2>&1 && return
  echo "${0##*/}: Docker is installed but this user cannot use it. Run: sudo usermod -aG docker \$USER, then log out and in again (or start this script with: sg docker -c 'bash $0')" >&2; exit 1
}
