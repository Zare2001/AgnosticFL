# deploy/nvflare-vm

Scripts for the NVFlare hospital machine of the reference testbed: they install, start, stop and check the standard NVFlare clients of the hospitals on this machine (`nvf-h1` and `nvf-h2` by default). The hospitals run no hub software; the training code comes with each NVFlare job. Background: [NVFlare guide](../../docs/frameworks/nvflare.md); all machines: [deploy](../README.md).

Every script prints its description and usage with `--help`. Run them from the repository root.

## First start

| Step | Command | Result |
|---|---|---|
| 1. Request | `bash deploy/nvflare-vm/install.sh`, then `bash deploy/nvflare-vm/request.sh <site>` per site | Python environment and data files; per site a private key (stays here) and `<site>.request.zip` with its public key hash |
| 2. Send | send the request zip and the hash to the operator, who answers with `<site>.signed.zip` and the root CA fingerprint | put the signed zip in `~/flhub-runtime/nvflare/incoming/` and the fingerprint in `~/flhub-runtime/nvflare/rootCA.fingerprint` (or set `NVF_CA_FINGERPRINT`) |
| 3. Install | `bash deploy/nvflare-vm/install.sh` | builds each site's startup kit here with `nvflare package`; refuses another root CA or another key |
| 4. Start | `bash deploy/nvflare-vm/start.sh` | clients registered with the NVFlare server; a cron watchdog restarts them until `stop.sh` |
| 5. Check | `bash deploy/nvflare-vm/status.sh` | one line per site, then `status: HEALTHY` (exit 0) or `status: NOT HEALTHY` (exit 1) |

`install.sh` runs twice: step 1 needs its Python environment for `request.sh`, step 3 builds the kits. It is idempotent. When a site has no kit, `install.sh`, `start.sh` and `status.sh` print the next step for that site (`next: …`).

On the testbed, step 2 went through the message bus in [`tools/`](../../tools/README.md); `request.sh` prints the bus command and the text of the message. Elsewhere, use your own secure channel. The request zip, the signed zip and the fingerprint are public; the private key is not sent.

## Daily use

| Command | What it does |
|---|---|
| `start.sh [site ...]` | starts the sites (default: all base sites) and waits up to 60 s for each registration |
| `stop.sh [site ...]` | stops the sites and turns their watchdog off |
| `status.sh [site ...]` | client process, connection to the server, job processes, watchdog, data file |
| `logs.sh [<site>\|watchdog] [-f]` | the last lines of the client logs; `-f` keeps following one site |
| `request.sh <site> --force` | a new key and request for a site (for a new certificate) |
| `extra.sh install\|start\|stop\|status` | the two extra hospitals of the 12-site test (`nvf-h7`, `nvf-h8`) |
| `switch_s2.sh` | the one-time switch to job-shipped `flhub_core` ([guide](../../docs/frameworks/nvflare.md#3-client-side-what-the-hospital-code-must-contain)) |

Log files of a site: `~/flhub-runtime/nvflare/sites/<site>/log.txt` (client, shown by `logs.sh`) and `<site>/<job id>/log.txt` (training). Watchdog log: `~/flhub-runtime/nvflare/sites/watchdog.log`.

## Settings

Set these in the environment to override the defaults of [`common.sh`](common.sh). Hosts and ports come from [`../topology.env`](../topology.env), versions from [`../versions.env`](../versions.env).

| Variable | Default | What |
|---|---|---|
| `NVF_SITES` | the NVFlare sites of `topology.env` | base sites on this machine |
| `NVF_EXTRA_SITES` | `nvf-h7 nvf-h8` | sites of `extra.sh` |
| `NVF_VENV` | `~/venvs/nvflare` | Python environment of the clients |
| `NVF_SITES_DIR` | `~/flhub-runtime/nvflare/sites` | one startup kit and workspace per site |
| `NVF_INCOMING` | `~/flhub-runtime/nvflare/incoming` | signed zips from the operator |
| `NVF_REQ_DIR` | `~/flhub-runtime/nvflare/requests` | each site's key and request until its kit is built |
| `NVF_CA_FINGERPRINT` | content of `NVF_CA_FINGERPRINT_FILE` | sha256 of the operator's root CA |
| `NVF_CA_FINGERPRINT_FILE` | `~/flhub-runtime/nvflare/rootCA.fingerprint` | file with that fingerprint |
| `NVF_PROJECT` | `flhub` | NVFlare project name in the request |
| `FLHUB_DATA_DIR` | `~/flhub-data` | data files `<site>.csv` and `<variant>-<site>.csv` |

## Experiment tooling

Not needed to run the hospitals; used for the measurements in [results](../../docs/results/README.md).

| File | What |
|---|---|
| `inject.sh`, `inject_watch.py` | fault injection at a chosen round: kill or restart a client, kill its training process |
| `straggler.sh` | CPU limit for one site (needs `sudo`) |
| `netem.sh` | link shaping toward the NVFlare server, with an automatic revert timer (needs `sudo`) |
| `sysmon.sh`, `run_follow.py` | resource monitoring per run; sends summaries to central over the bus |
| `endstate.sh` | checks that no shaping, throttling or injection is left and that the base sites are healthy |
| `analysis/` | scripts behind the NVFlare numbers of two experiments |

Problems: [troubleshooting in the NVFlare guide](../../docs/frameworks/nvflare.md#7-troubleshooting) and in the [guide](../../docs/guide.md).
