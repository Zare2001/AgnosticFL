# Shared settings for deploy/nvflare-vm/*.sh (sourced). Hospital side: NVFlare clients only.
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
. "$REPO/deploy/topology.env"
. "$REPO/deploy/versions.env"

NVF_VENV="${NVF_VENV:-$HOME/venvs/nvflare}"
NVF_SITES_DIR="${NVF_SITES_DIR:-$HOME/flhub-runtime/nvflare/sites}"     # one startup kit per hospital
NVF_INCOMING="${NVF_INCOMING:-$HOME/flhub-runtime/nvflare/incoming}"   # kits received from the operator
# Distributed provisioning: each site makes its own key and request here (request.sh); the key never
# leaves this machine. The operator returns <site>.signed.zip (certificate + rootCA.pem) into
# $NVF_INCOMING; install.sh builds the kit with `nvflare package`, checking the root CA fingerprint
# that the operator published (NVF_CA_FINGERPRINT, or the file $NVF_CA_FINGERPRINT_FILE).
NVF_PROJECT="${NVF_PROJECT:-flhub}"
NVF_REQ_DIR="${NVF_REQ_DIR:-$(dirname "$NVF_SITES_DIR")/requests}"
NVF_CA_FINGERPRINT_FILE="${NVF_CA_FINGERPRINT_FILE:-$(dirname "$NVF_SITES_DIR")/rootCA.fingerprint}"
FLHUB_DATA_DIR="${FLHUB_DATA_DIR:-$HOME/flhub-data}"
NVF_SITES="${NVF_SITES:-$(for s in $SITES; do IFS=: read -r id fw _ <<<"$s"; if [ "$fw" = nvflare ]; then printf '%s ' "$id"; fi; done)}"
NVF_SITES="${NVF_SITES% }"

# Server of a site's kit ("host:port"), from startup/fed_client.json.
nvf_target() {
  python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["servers"][0]["service"]["target"])' \
    "$NVF_SITES_DIR/$1/startup/fed_client.json"
}
# Warns, with the fix, when the kit's server name does not resolve or its port does not answer.
# Only a warning: the client is started anyway and keeps trying until the server is there.
nvf_preflight() {
  local site=$1 target host port
  target=$(nvf_target "$site" 2>/dev/null) || return 0
  host=${target%:*}; port=${target##*:}
  if ! getent ahostsv4 "$host" >/dev/null; then
    echo "start: warning: $site: the server name '$host' does not resolve; fix: echo \"$FLHUB_CENTRAL_IP $host\" | sudo tee -a /etc/hosts" >&2
  elif ! timeout 3 bash -c "</dev/tcp/$host/$port" 2>/dev/null; then
    echo "start: warning: $site: no answer from the NVFlare server $target (server stopped, or a firewall); the client keeps trying" >&2
  fi
}
# What a site without a startup kit must do next (request -> operator signs -> install).
nvf_kit_hint() {
  local site=$1
  if [ -f "$NVF_INCOMING/$site.signed.zip" ]; then
    echo "next: bash deploy/nvflare-vm/install.sh  (builds the kit from $NVF_INCOMING/$site.signed.zip)"
  elif [ -f "$NVF_REQ_DIR/$site/$site.key" ]; then
    echo "next: send $NVF_REQ_DIR/$site/$site.request.zip to the operator, put the answer $site.signed.zip in $NVF_INCOMING, run install.sh"
  else
    echo "next: bash deploy/nvflare-vm/request.sh $site"
  fi
}

nvf_pid_alive() { [ -f "$1" ] && kill -0 "$(cat "$1")" 2>/dev/null; }
# A site name: lowercase letters, digits and hyphens, starting with a letter or digit, at most 63
# characters. NVFlare client names, Docker names and the other frameworks all accept it.
NVF_NAME_RULE='lowercase letters, digits and "-", starting with a letter or digit, at most 63 characters'
nvf_name_ok() { [[ "$1" =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]]; }
# exact site check: a valid name and a word of the list $2 (no substring match)
nvf_site_in() {
  local x
  nvf_name_ok "$1" || return 1
  for x in $2; do [ "$x" = "$1" ] && return 0; done
  return 1
}
# NVFlare organisation of a site, the same rule as deploy/central/nvflare/common.sh: nvf-h<N> keeps
# hospital<N> (certificates already issued stay valid); any other name with "-" replaced by "_"
# (NVFlare allows only letters, digits and "_" in an organisation).
nvf_org_of() { case "$1" in nvf-h[0-9]*) [[ "$1" =~ ^nvf-h([0-9]+)$ ]] && { echo "hospital${BASH_REMATCH[1]}"; return; } ;; esac; echo "${1//-/_}"; }
# The sites among "$@" for which flhub_core has benchmark data (others bring their own <site>.csv).
nvf_benchmark_sites() {
  PYTHONPATH="$REPO/flhub_core/src" "$NVF_VENV/bin/python" -c '
import sys
from flhub_core import data
known = set(data.SITES)
print(" ".join(s for s in sys.argv[1:] if s in known))' "$@"
}
nvf_data_hint() { echo "$1: not a benchmark site; put its data in $FLHUB_DATA_DIR/$1.csv"; }

# Watchdog: one cron line per sites dir runs `start.sh --watchdog` every minute, which starts every
# site of that dir with an enabled marker ($ws/.enabled: start.sh sets it, stop.sh removes it).
# It covers what the kit's own restart loop cannot: a dead daemon, a daemon that gave up, a reboot.
NVF_CRON_TAG="# flhub-nvflare-watchdog $NVF_SITES_DIR"
nvf_enabled_sites() {
  local m
  for m in "$NVF_SITES_DIR"/*/.enabled; do [ -e "$m" ] && basename "$(dirname "$m")"; done
  return 0
}
nvf_watchdog_sync() {  # the cron line exists iff a site of this sites dir is enabled
  local line cur want
  line="* * * * * NVF_SITES_DIR=$NVF_SITES_DIR NVF_VENV=$NVF_VENV FLHUB_DATA_DIR=$FLHUB_DATA_DIR"
  line+=" bash $REPO/deploy/nvflare-vm/start.sh --watchdog >> $NVF_SITES_DIR/watchdog.log 2>&1 $NVF_CRON_TAG"
  cur=$(crontab -l 2>/dev/null || true)
  # other lines: not ending with this dir's tag, and not the older form (the tag without a directory)
  want=$(awk -v tag="$NVF_CRON_TAG" 'NF && substr($0, length($0) - length(tag) + 1) != tag \
    && $0 !~ /# flhub-nvflare-watchdog$/' <<<"$cur")
  if [ -n "$(nvf_enabled_sites)" ]; then want=$(printf '%s\n%s' "$want" "$line" | sed '/^$/d'); fi
  [ "$want" = "$cur" ] || printf '%s\n' "$want" | sed '/^$/d' | crontab -
}

# Builds and installs one site's kit from the operator's <site>.signed.zip and this site's own request
# ($NVF_REQ_DIR/<site>, made by request.sh). `nvflare package` refuses a root CA whose fingerprint is
# not the published one, and a certificate that is not for this site's key. Afterwards the key exists
# only in the kit; the signed zip (public) is deleted.
nvf_install_signed() {
  local zip=$1 allowed=$2 site fp tmp kit
  site=$(basename "$zip" .signed.zip)
  if ! nvf_site_in "$site" "$allowed"; then
    echo "install: signed zip for unexpected site '$site' (expected: $allowed)" >&2; return 1
  fi
  [ -f "$NVF_REQ_DIR/$site/$site.key" ] || { echo "install: no request with a key for $site in $NVF_REQ_DIR/$site (request.sh $site)" >&2; return 1; }
  fp="${NVF_CA_FINGERPRINT:-}"
  [ -n "$fp" ] || { [ -f "$NVF_CA_FINGERPRINT_FILE" ] && fp=$(cat "$NVF_CA_FINGERPRINT_FILE"); }
  [ -n "$fp" ] || { echo "install: root CA fingerprint unknown: set NVF_CA_FINGERPRINT or write $NVF_CA_FINGERPRINT_FILE (from the operator's bus message)" >&2; return 1; }
  if nvf_pid_alive "$NVF_SITES_DIR/$site/daemon_pid.fl"; then
    echo "install: $site is running; stop it first (stop.sh $site)" >&2; return 1
  fi
  tmp=$(mktemp -d); chmod 700 "$tmp"
  if ! "$NVF_VENV/bin/nvflare" package "$zip" -w "$tmp/ws" --request-dir "$NVF_REQ_DIR/$site" \
       --fingerprint "$fp" > "$tmp/package.log" 2>&1; then
    tail -5 "$tmp/package.log" >&2; rm -rf "$tmp"; return 1
  fi
  kit=$(ls -d "$tmp"/ws/*/prod_*/"$site" 2>/dev/null | head -1)
  if [ -z "$kit" ] || [ ! -f "$kit/startup/fed_client.json" ] || [ ! -f "$kit/startup/client.key" ]; then
    echo "install: nvflare package made no client kit for $site" >&2; rm -rf "$tmp"; return 1
  fi
  if ! cmp -s "$kit/startup/client.key" "$NVF_REQ_DIR/$site/$site.key"; then
    echo "install: kit key is not $site's own request key" >&2; rm -rf "$tmp"; return 1
  fi
  mkdir -p "$NVF_SITES_DIR" && chmod 700 "$NVF_SITES_DIR"
  rm -rf "${NVF_SITES_DIR:?}/$site"
  mv "$kit" "$NVF_SITES_DIR/$site" && rm -rf "$tmp"
  chmod -R go-rwx "$NVF_SITES_DIR/$site"
  rm -f "$NVF_REQ_DIR/$site/$site.key" "$zip"
  echo "install: kit $site -> $NVF_SITES_DIR/$site (built here; root CA $fp)"
}

# Data provisioning tool: the repo's flhub_core (not a hospital runtime), with the venv's numpy.
nvf_data() { PYTHONPATH="$REPO/flhub_core/src" FLHUB_DATA_DIR="$FLHUB_DATA_DIR" "$NVF_VENV/bin/python" -m flhub_core.data "$@"; }
NVF_EXTRA_SITES="${NVF_EXTRA_SITES-nvf-h7 nvf-h8}"  # extra sites of the 12-site run (deploy/nvflare-vm/experiments/extra.sh)
