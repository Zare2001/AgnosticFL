# Shared settings for the Flower hospital SuperNodes on the Flower hospital machine.
# Sourced by install.sh / start.sh / stop.sh / status.sh. Overridable via environment:
#   FLHUB_SUPERLINK      SuperLink Fleet API, <host>:<port> (default: FLHUB_CENTRAL_IP and
#                        FLOWER_FLEET_PORT of deploy/topology.env;
#                        island mode: 127.0.0.1:9092)
#   FLHUB_FLOWER_VENV    venv (default ~/venvs/flower)
#   FLHUB_FLOWER_RUNTIME runtime dir for pids, logs, FLWR_HOME (default ~/flhub-runtime/flower)
#   FLHUB_DATA_DIR       site CSVs (default ~/flhub-data)
#   FLHUB_FLOWER_NODES   "site:port ..." (default: the flower sites of SITES in deploy/topology.env,
#                        local ports from 9094 up: flw-h5:9094 flw-h6:9095; island tests use other ports)
#   FLOWER_TLS           1: TLS to the SuperLink (root certificate $FLOWER_CA) and SuperNode authentication
#                        with the site's own key $KEY_DIR/<site> (keygen.sh); 0: --insecure, no key.
#                        Default: 1 once the CA certificate $FLOWER_CA is installed, else 0
#   FLOWER_CA            the Flower CA certificate from central (default $RUNTIME/ca.crt)
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
. "$REPO/deploy/versions.env"
. "$REPO/deploy/topology.env"
VENV="${FLHUB_FLOWER_VENV:-$HOME/venvs/flower}"
RUNTIME="${FLHUB_FLOWER_RUNTIME:-$HOME/flhub-runtime/flower}"
DATA_DIR="${FLHUB_DATA_DIR:-$HOME/flhub-data}"
SUPERLINK="${FLHUB_SUPERLINK:-$FLHUB_CENTRAL_IP:$FLOWER_FLEET_PORT}"
topology_nodes() { local e p=9094; for e in $SITES; do e="${e%:*}"; [ "${e#*:}" = flower ] && { printf '%s:%s ' "${e%%:*}" "$p"; p=$((p + 1)); }; done; return 0; }
NODES="${FLHUB_FLOWER_NODES:-$(topology_nodes)}"   # site_id:local SuperNode runtime API port
FLOWER_CA="${FLOWER_CA:-$RUNTIME/ca.crt}"
if [ -z "${FLOWER_TLS:-}" ]; then
  if [ -f "$FLOWER_CA" ]; then FLOWER_TLS=1; else FLOWER_TLS=0; fi
fi
# Hints that name a command ("next: ...") are printed only for the default node set: island.sh and
# extra.sh run the same scripts with another runtime dir, where the plain command would not apply.
if [ -z "${FLHUB_FLOWER_RUNTIME:-}${FLHUB_FLOWER_NODES:-}" ]; then HINTS=1; else HINTS=0; fi
KEY_DIR="$RUNTIME/keys"           # <site> (private, never leaves this machine) and <site>.pub
export PATH="$VENV/bin:$PATH"     # flower-superexec / flwr-clientapp are found via PATH

site_log() { echo "$RUNTIME/logs/supernode-$1.log"; }
known_sites() { local e; for e in $NODES; do printf '%s ' "${e%%:*}"; done; }
SITE_RULE='^[a-z0-9][a-z0-9-]{0,62}$'   # lowercase letters, digits and hyphens, at most 63 characters
has_data() { local f; for f in "$DATA_DIR/$1.csv" "$DATA_DIR"/*-"$1".csv; do [ -f "$f" ] && return 0; done; return 1; }
is_benchmark_site() {  # the benchmark data of flhub_core has a partition for this site name
  "$VENV/bin/python" -c 'import sys; from flhub_core.data import SITES; sys.exit(sys.argv[1] not in SITES)' "$1" 2>/dev/null
}
data_hint() {  # what to do about a site without data
  if is_benchmark_site "$1"; then echo "bash deploy/flower-vm/install.sh makes the benchmark files"
  else echo "not a benchmark site; put its data in $DATA_DIR/$1.csv"; fi
}
pid_alive() { [ -f "$1" ] && kill -0 "$(cat "$1")" 2>/dev/null; }
descendants() { local c; for c in $(pgrep -P "$1"); do echo "$c"; descendants "$c"; done; }
node_port() { local e; for e in $NODES; do [ "${e%%:*}" = "$1" ] && echo "${e##*:}"; done; return 0; }
supernode_pid() {  # the site's flower-supernode process (child of its supervisor supernode.sh)
  local pidf="$RUNTIME/run/supernode-$1.pid"
  pid_alive "$pidf" && pgrep -P "$(cat "$pidf")" -f flower-supernode | head -1
}
stop_site() {  # stop_site <site>: stop one SuperNode with its supervisor and children (idempotent)
  local site="$1" pidf="$RUNTIME/run/supernode-$1.pid" pid kids
  if ! pid_alive "$pidf"; then echo "$site: not running"; rm -f "$pidf"; return 0; fi
  pid="$(cat "$pidf")"
  kids="$(descendants "$pid")"
  kill "$pid"
  for _ in $(seq 20); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
  kill -0 "$pid" 2>/dev/null && kill -9 "$pid"
  for k in $kids; do kill "$k" 2>/dev/null || true; done
  rm -f "$pidf"
  echo "$site: stopped (pid $pid)"
}
supernode_tls_args() {  # sets the array CONN_ARGS: flower-supernode connection arguments for site $1
  if [ "$FLOWER_TLS" = 1 ]; then
    CONN_ARGS=(--root-certificates "$FLOWER_CA" --auth-supernode-private-key "$KEY_DIR/$1")
  else
    CONN_ARGS=(--insecure)
  fi
}
