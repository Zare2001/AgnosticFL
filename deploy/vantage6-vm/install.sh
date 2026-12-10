#!/usr/bin/env bash
# Install the vantage6 hospital nodes of this VM (the vantage6 sites of deploy/topology.env;
# testbed: v6-h3 and v6-h4) on the vantage6 VM (idempotent).
# A hospital installs only the standard vantage6 node (vantage6 CLI + Docker). Hub-specific are
# only: the server address, the node API keys and the allowed algorithm image.
# Node API keys are made HERE, by the hospital: make_key.sh <site> writes
# ~/flhub-runtime/vantage6/keys/<site>.key and sends it encrypted to central, which registers it
# (deploy/central/vantage6/register_node.sh); then make_key.sh <site> --confirm <fp>. Only a
# confirmed key is used.
# Usage: bash deploy/vantage6-vm/install.sh [--island]
#   --island     development setup: server on this VM (host.docker.internal:7601), image from localhost:5050
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/deploy/topology.env"
. "$REPO/deploy/versions.env"
. "$REPO/deploy/vantage6-vm/common.sh"
SITES="$V6_BASE_SITES"
RT="$V6_NODE_RT"
VENV="$V6_NODE_VENV"
DATA_VENV="$HOME/venvs/flhub-data"
ISLAND=0
while [ $# -gt 0 ]; do
  case "$1" in
    --island) ISLAND=1 ;;
    *) echo "unknown option $1 (see --help)" >&2; exit 2 ;;
  esac
  shift
done
log() { echo "[v6-vm-install] $*"; }
need uv "see https://docs.astral.sh/uv/ (curl -LsSf https://astral.sh/uv/install.sh | sh)"
need_docker
command -v envsubst >/dev/null || sudo apt-get install -y -q gettext-base >/dev/null
mkdir -p "$RT"; chmod 700 "$HOME/flhub-runtime" "$RT"

# --- 1. the standard vantage6 node CLI ---
if [ ! -x "$VENV/bin/python" ]; then uv venv --python "$PYTHON_VERSION" "$VENV"; fi
uv pip install -q --python "$VENV/bin/python" "vantage6==$VANTAGE6_VERSION"
docker pull -q "$V6_NODE_IMAGE" >/dev/null
log "vantage6 node CLI $VANTAGE6_VERSION in $VENV, node image $V6_NODE_IMAGE"

# --- 2. the operator's registry is plain HTTP: allow it in the Docker daemon ---
if [ "$ISLAND" = 1 ]; then
  REGISTRY="localhost:$REGISTRY_PORT"; SERVER_URL="http://host.docker.internal"
  EXTRA=$'node_extra_hosts:\n  host.docker.internal: host-gateway'
else
  REGISTRY="$FLHUB_CENTRAL_IP:$REGISTRY_PORT"; SERVER_URL="http://$FLHUB_CENTRAL_IP"; EXTRA=""
  changed="$(sudo python3 - "$REGISTRY" <<'PY'
import json, os, sys
path, reg = "/etc/docker/daemon.json", sys.argv[1]
cfg = json.load(open(path)) if os.path.exists(path) and os.path.getsize(path) else {}
if reg in cfg.get("insecure-registries", []):
    print("no")
else:
    cfg.setdefault("insecure-registries", []).append(reg)
    with open(path, "w") as f:
        json.dump(cfg, f, indent=2)
    print("yes")
PY
)"
  if [ "$changed" = yes ]; then
    log "added $REGISTRY to insecure-registries; restarting Docker (nodes restart with start.sh)"
    sudo systemctl restart docker
  fi
fi

# --- 3. hospital data (simulation only: a real hospital already has its files) ---
# the stage-1 file <site>.csv and every stage-2 variant <variant>-<site>.csv, written once by the
# repo's flhub_core data module (numpy only) and checked against the committed manifests
if [ ! -x "$DATA_VENV/bin/python" ]; then uv venv -q --python "$PYTHON_VERSION" "$DATA_VENV"; fi
uv pip install -q --python "$DATA_VENV/bin/python" "numpy==$NUMPY_VERSION"
materialize() { PYTHONPATH="$REPO/flhub_core/src" "$DATA_VENV/bin/python" -m flhub_core.data materialize --out "$V6_DATA_DIR" "$@"; }
# benchmark data exists only for the site names flhub_core knows; other sites bring their own file
read -r STAGE1 BENCH <<<"$(PYTHONPATH="$REPO/flhub_core/src" "$DATA_VENV/bin/python" -c '
import sys; from flhub_core import data as d
known = set(d.SITES) | {s for v in d.all_variants() for s in d.variant_sites(v)}
print(",".join(s for s in sys.argv[1:] if s in d.SITES) or "-", ",".join(s for s in sys.argv[1:] if s in known) or "-")' $SITES)"
[ "$STAGE1" = - ] || materialize --sites ${STAGE1//,/ } >/dev/null
[ "$BENCH" = - ] || materialize --variants all --sites ${BENCH//,/ } --manifests "$REPO/configs/stage2/partitions" | sed 's/^/[v6-vm-install] data /'
for s in $SITES; do case ",$BENCH," in *",$s,"*) ;; *) log "$(no_data_hint "$s")" ;; esac; done

# --- 4. one standard node config per hospital (`v6 node new` is interactive only), with the
#        hospital's own confirmed key (make_key.sh; never in git) ---
ALLOWED="$(allowed_images "$REGISTRY")"
nodata=""
for s in $SITES; do site_has_data "$s" || nodata="$nodata $s"; done
if [ -n "$nodata" ]; then
  for s in $nodata; do no_data_hint "$s" >&2; done
  echo "[v6-vm-install] then run this script again (a node starts only with at least one data file)" >&2
  exit 1
fi
missing=""
for s in $SITES; do site_key "$s" >/dev/null || missing="$missing $s"; done
if [ -n "$missing" ]; then
  cat >&2 <<EOF
[v6-vm-install] the node CLI, the node image and the data are ready, but there is no registered node
API key for:$missing. Per site:
  1. bash deploy/vantage6-vm/make_key.sh <site>                 # makes the key, sends it encrypted to central
  2. central registers it (deploy/central/vantage6/register_node.sh) and reports fp=<fingerprint>
  3. bash deploy/vantage6-vm/make_key.sh <site> --confirm <fp>
Then run this script again.
EOF
  exit 1
fi
for s in $SITES; do
  key="$(site_key "$s")"
  render_node_config "$s" "$s" "$key" "$SERVER_URL" "$ALLOWED" "$EXTRA"
  log "node config ~/.config/vantage6/node/$s.yaml -> $SERVER_URL:$V6_SERVER_PORT ($(node_databases "$s" | grep -c label) databases, key $(key_source "$s"))"
done
echo "$([ "$ISLAND" = 1 ] && echo island || echo central)" > "$RT/node-mode"

# --- 5. watchdog: re-run start.sh every minute while the nodes are enabled (start.sh/stop.sh) ---
cron_set 'deploy/vantage6-vm/start.sh' \
  "* * * * * [ -f $RT/nodes.enabled ] && flock -n $RT/watchdog.lock bash $REPO/deploy/vantage6-vm/start.sh >> $RT/watchdog.log 2>&1"
log "watchdog cron entry installed (log $RT/watchdog.log)"
# --- 6. housekeeping: delete finished per-run task folders the nodes never delete (taskdir_gc.sh) ---
cron_set 'deploy/vantage6-vm/taskdir_gc.sh' \
  "* * * * * flock -n $RT/taskdir_gc.lock bash $REPO/deploy/vantage6-vm/taskdir_gc.sh >> $RT/taskdir_gc.log 2>&1"
log "task-folder GC cron entry installed (log $RT/taskdir_gc.log)"
log "done; allowed algorithm images: $ALLOWED"
log "next: bash deploy/vantage6-vm/start.sh && bash deploy/vantage6-vm/status.sh"
