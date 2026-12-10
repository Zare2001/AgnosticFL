# Shared settings for deploy/central/nvflare/*.sh (sourced, not executed).
# Override any NVF_* variable in the environment, e.g. NVF_SERVER_NAME=localhost for an island.
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
. "$REPO/deploy/topology.env"
[ -f "$REPO/deploy/versions.env" ] && . "$REPO/deploy/versions.env"

NVF_VENV="${NVF_VENV:-$HOME/venvs/nvflare}"
NVF_RUNTIME="${NVF_RUNTIME:-$HOME/flhub-runtime/nvflare/server}"
NVF_SERVER_NAME="${NVF_SERVER_NAME:-$FLHUB_CENTRAL_HOSTNAME}"
NVF_PROJECT="${NVF_PROJECT:-flhub}"
NVF_ADMIN_USER="${NVF_ADMIN_USER:-admin@flhub.local}"
NVF_FL_PORT="${NVF_FL_PORT:-$NVFLARE_FL_PORT}"
NVF_ADMIN_PORT="${NVF_ADMIN_PORT:-$NVFLARE_ADMIN_PORT}"
NVF_ADAPTER_PORT="${NVF_ADAPTER_PORT:-$ADAPTER_NVFLARE_PORT}"
NVF_HUB_URL="${NVF_HUB_URL:-http://127.0.0.1:$HUB_CORE_PORT}"
# NVFlare hospitals: the sites of deploy/topology.env SITES with framework nvflare (status.sh needs
# them online). NVF_EXTRA_SITES are served as well but may stay offline; the default is the testbed's
# two extra sites of the 12-site test. Any name of the form nvf_name_ok below works.
NVF_BASE_SITES="${NVF_BASE_SITES:-$(for s in $SITES; do IFS=: read -r id fw _ <<<"$s"; if [ "$fw" = nvflare ]; then printf '%s ' "$id"; fi; done)}"
NVF_BASE_SITES="${NVF_BASE_SITES% }"
NVF_EXTRA_SITES="${NVF_EXTRA_SITES-nvf-h7 nvf-h8}"  # served; offline except in the 12-site test
NVF_SITES="${NVF_SITES:-$NVF_BASE_SITES${NVF_EXTRA_SITES:+ $NVF_EXTRA_SITES}}"

NVF_WS="$NVF_RUNTIME/ws"
NVF_PROD="$NVF_WS/$NVF_PROJECT/prod_00"
NVF_SERVER_KIT="$NVF_PROD/$NVF_SERVER_NAME"
NVF_ADMIN_KIT="$NVF_PROD/$NVF_ADMIN_USER"
NVF_KITS_OUT="$NVF_RUNTIME/kits"   # not used: central makes no hospital kits
# Distributed provisioning (NVFlare 2.9 `nvflare cert`): central is project admin with its own root CA.
# Only the CA key, the server key and the adapter's admin key exist on central; hospitals send a
# request zip (CSR, no key) and get back a signed zip (their certificate + rootCA.pem).
NVF_CA_DIR="$NVF_RUNTIME/ca"                 # rootCA.pem, rootCA.key, ca.json (mode 700)
NVF_PROFILE="$NVF_RUNTIME/project_profile.yaml"
NVF_REQ_DIR="$NVF_RUNTIME/requests"          # the server's and the admin's own requests (their keys)
NVF_SIGNED_OUT="$NVF_RUNTIME/signed"         # <site>.signed.zip to return to the hospital
NVF_ISSUED="$NVF_RUNTIME/issued"             # <site>.crt: last certificate issued per hospital
NVF_ADMIN_ROLE="${NVF_ADMIN_ROLE:-lead}"     # distributed provisioning has no project_admin users
NVF_SCHEME="${NVF_SCHEME:-http}"
NVF_CONN_SEC="${NVF_CONN_SEC:-mtls}"
NVF_JOBS="$NVF_RUNTIME/jobs"
NVF_LOGS="$NVF_RUNTIME/logs"
NVF_ADAPTER_PID="$NVF_RUNTIME/adapter.pid"

nvf_port_open() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
nvf_pid_alive() { [ -f "$1" ] && kill -0 "$(cat "$1")" 2>/dev/null; }

# SHA256 fingerprint of the root CA, in the form `nvflare package --fingerprint` takes.
nvf_ca_fingerprint() { openssl x509 -in "$NVF_CA_DIR/rootCA.pem" -noout -fingerprint -sha256 | cut -d= -f2; }
# A site name: lowercase letters, digits and hyphens, 1 to 63 characters (accepted by NVFlare,
# vantage6, Docker and Flower alike).
nvf_name_ok() { [[ "$1" =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]]; }
# Organisation of a hospital in its certificate: nvf-h<N> -> hospital<N> (the testbed's names, so
# certificates already issued stay valid); any other name -> the name with "-" as "_" (NVFlare
# allows only letters, digits and "_" in an organisation). approve.sh applies the same rule.
nvf_org_of() { if [[ "$1" =~ ^nvf-h([0-9]+)$ ]]; then echo "hospital${BASH_REMATCH[1]}"; else echo "${1//-/_}"; fi; }
