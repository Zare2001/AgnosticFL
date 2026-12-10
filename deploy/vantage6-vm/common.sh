# Shared settings and helpers for the vantage6 VM scripts (sourced, not run). The sourcing script
# sets REPO and sources deploy/topology.env and deploy/versions.env first.
V6_DATA_DIR="${V6_DATA_DIR:-$HOME/flhub-data}"
V6_NODE_IMAGE="${V6_NODE_IMAGE:-ghcr.io/vantage6/infrastructure/node:$VANTAGE6_VERSION}"
# the hospitals of this VM: the vantage6 sites of SITES in deploy/topology.env (testbed: v6-h3 v6-h4)
V6_BASE_SITES="$(for s in $SITES; do case "$s" in *:vantage6:*) printf '%s ' "${s%%:*}" ;; esac; done)"
V6_BASE_SITES="${V6_BASE_SITES% }"
V6_EXTRA_SITES="${V6_EXTRA_SITES:-v6-h9 v6-h10}"   # extra sites of the 12-site test (experiments/extra.sh)
V6_NODE_RT="$HOME/flhub-runtime/vantage6"   # run-time state of the nodes: keys, watchdog marker, logs
V6_NODE_VENV="$HOME/venvs/v6"               # the standard vantage6 node CLI (install.sh)
# (island.sh sets V6_RT / V6_VENV for its own server; the node settings above are separate names)

# v6_site_ok SITE: SITE is a valid name (lowercase letters, digits, hyphens; 1-63 characters, not
# starting with a hyphen) and one of this VM's sites (V6_BASE_SITES or V6_EXTRA_SITES); else says why
v6_site_ok() {
  [[ "$1" =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]] || { echo "site name $1: use lowercase letters, digits and hyphens (1-63 characters, not starting with a hyphen)" >&2; return 1; }
  case " $V6_BASE_SITES $V6_EXTRA_SITES " in *" $1 "*) return 0 ;; esac
  echo "site $1 is not a vantage6 site of deploy/topology.env (SITES) or V6_EXTRA_SITES ($V6_EXTRA_SITES)" >&2; return 1
}
# site_has_data SITE: at least one data file of SITE in V6_DATA_DIR (<site>.csv or <variant>-<site>.csv)
site_has_data() {
  [ -f "$V6_DATA_DIR/$1.csv" ] && return 0
  compgen -G "$V6_DATA_DIR/*-$1.csv" >/dev/null
}
# no_data_hint SITE: what to do for a site without data files
no_data_hint() { echo "$1: not a benchmark site; put its data in $V6_DATA_DIR: <variant>-$1.csv per data variant the runs use, $1.csv for runs without a variant"; }

# need CMD HINT: stop with a readable message when a required program is missing
need() {
  command -v "$1" >/dev/null 2>&1 || { echo "$1 is not installed: $2" >&2; exit 1; }
}
# need_docker: Docker is installed and this user may use it
need_docker() {
  need docker "sudo apt-get install -y docker.io && sudo usermod -aG docker \$USER, then log in again"
  docker info >/dev/null 2>&1 || { echo "this user cannot use Docker: sudo usermod -aG docker \$USER, then log out and in again (or start Docker: sudo systemctl start docker)" >&2; exit 1; }
}

# allowed_images REGISTRY: the node policy regex for the one algorithm image a node may run
allowed_images() {
  echo "^$(echo "$1" | sed 's/\./\\./g')/flhub/v6-train(:[A-Za-z0-9._-]+)?(@sha256:[a-f0-9]{64})?\$"
}

# vantage6 database label of a data variant; must equal adapters.vantage6.service.db_label
# (docs/design/decisions.md, ADR-014)
db_label() { echo "$1" | sed 's/[^A-Za-z0-9_]/_/g'; }

# node `databases:` entries of one site: the stage-1 file as `default` (if present) and one entry
# per stage-2 variant file <variant>-<site>.csv
node_databases() {
  local site="$1" f v
  if [ -f "$V6_DATA_DIR/$site.csv" ]; then
    printf -- '- label: default\n  uri: %s\n  type: csv\n' "$V6_DATA_DIR/$site.csv"
  fi
  for f in "$V6_DATA_DIR"/*-"$site".csv; do
    [ -f "$f" ] || continue
    v="$(basename "$f" "-$site.csv")"
    printf -- '- label: %s\n  uri: %s\n  type: csv\n' "$(db_label "$v")" "$f"
  done
}

# render_node_config NODE SITE API_KEY SERVER_URL ALLOWED_IMAGE_REGEX [EXTRA_YAML]
# writes ~/.config/vantage6/node/NODE.yaml (mode 600) from node.template.yaml
render_node_config() {
  local node="$1" site="$2"
  mkdir -p "$HOME/.config/vantage6/node"
  (umask 077; V6_API_KEY="$3" V6_SERVER_URL="$4" V6_SERVER_PORT="$V6_SERVER_PORT" \
    V6_TASK_DIR="$HOME/.local/share/vantage6/node/$node" V6_DATABASES="$(node_databases "$site")" \
    V6_NODE_IMAGE="$V6_NODE_IMAGE" V6_ALLOWED_ALGORITHMS="$5" V6_SITE="$node" V6_EXTRA_CONFIG="${6:-}" \
    envsubst '${V6_API_KEY} ${V6_SERVER_URL} ${V6_SERVER_PORT} ${V6_TASK_DIR} ${V6_DATABASES} ${V6_NODE_IMAGE} ${V6_ALLOWED_ALGORITHMS} ${V6_SITE} ${V6_EXTRA_CONFIG}' \
    < "$REPO/deploy/vantage6-vm/node.template.yaml" > "$HOME/.config/vantage6/node/$node.yaml")
}

# node_running NODE: the node's container is up
node_running() { [ -n "$(docker ps -q --filter "name=^vantage6-$1-user$" 2>/dev/null)" ]; }
# node_connected NODE: the node's last connection log line says connected
node_connected() {
  local last
  last="$(docker logs "vantage6-$1-user" 2>&1 | grep -E 'Websocket connection established|Connected to the /tasks|Disconnected from the server' | tail -1 || true)"
  case "$last" in *Disconnected*|"") return 1 ;; *) return 0 ;; esac
}
# node_start NODE: standard `v6 node start` unless it runs already (exit 0 = started now, 1 = was running)
node_start() {
  node_running "$1" && return 1
  (cd "$HOME" && "$V6_NODE_VENV/bin/v6" node start -n "$1" --user >/dev/null)
}
# node_stop NODE: stop the node's container (exit 0 = stopped now, 1 = was not running). `v6 node
# stop` exits 1 on the root-owned log file (ADR-005); the containers are started with auto-remove.
node_stop() {
  local ids; ids="$(docker ps -q --filter "name=^vantage6-$1-user$")"
  [ -n "$ids" ] || return 1
  # shellcheck disable=SC2086
  docker stop $ids >/dev/null
}
# node_last_task NODE: "last task_id=<id>" of the newest task the node received (empty if none)
node_last_task() {
  docker logs "vantage6-$1-user" 2>&1 | grep -E 'New task has been added' | tail -1 \
    | sed 's/.*task_id=/last task_id=/; s/\x1b\[[0-9;]*m//g' | tr -d '\r' || true
}

# wait_connected NODE: until the node's last connection log line says connected (max 90 s)
wait_connected() {
  local node="$1"
  for _ in $(seq 1 90); do
    if node_connected "$node"; then return 0; fi
    sleep 1
  done
  echo "node $node not connected; docker logs vantage6-$node-user:" >&2
  docker logs --tail 15 "vantage6-$node-user" 2>&1 | grep -v -i api_key >&2
  return 1
}

# site_key SITE: the node API key of SITE: the hospital's own key file (make_key.sh), once central
# has registered it (make_key.sh --confirm: <key>.registered). There is no other source.
site_key() {
  local f="$HOME/flhub-runtime/vantage6/keys/$1.key"
  if [ -f "$f" ] && [ -f "$f.registered" ]; then tr -d '[:space:]' < "$f"; return 0; fi
  if [ -f "$f" ]; then
    echo "$f is not confirmed as registered: after central registers it, make_key.sh $1 --confirm <fp>" >&2
  else
    echo "no node API key for $1: run deploy/vantage6-vm/make_key.sh $1" >&2
  fi
  return 1
}
# key_source SITE: "own fp=<12 hex>" (for logs; never the key)
key_source() {
  echo "own fp=$(tr -d '[:space:]' < "$HOME/flhub-runtime/vantage6/keys/$1.key" | sha256sum | cut -c1-12)"
}

# cron_set MARKER [LINE]: remove this user's crontab lines that contain MARKER; with LINE, add it
# (so there is exactly one such entry). Other entries are kept.
cron_set() {
  local others; others="$(crontab -l 2>/dev/null | grep -v -F -- "$1" || true)"
  printf '%s\n%s\n' "$others" "${2:-}" | sed '/^$/d' | crontab -
}
# cron_count MARKER: number of crontab lines that contain MARKER
cron_count() { crontab -l 2>/dev/null | grep -c -F -- "$1" || true; }
