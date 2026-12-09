# deploy/nvflare-vm

The NVFlare hospital machine of the reference testbed: the standard NVFlare clients of the hospitals `nvf-h1` and `nvf-h2`. The training code comes with each NVFlare job; nothing of the hub is installed here. Every script answers `--help`. Background: [NVFlare guide](../../docs/frameworks/nvflare.md).

## Prerequisites

- Ubuntu with [uv](https://docs.astral.sh/uv/) and a checkout of this repository; hosts, ports and versions come from [`../topology.env`](../topology.env) and [`../versions.env`](../versions.env).
- The NVFlare server of the central machine reachable on port 8002, and its name in `/etc/hosts`: `echo "<central-ip> flhub-central" | sudo tee -a /etc/hosts`.
- From the operator: the sha256 fingerprint of the root CA, written to `~/flhub-runtime/nvflare/rootCA.fingerprint`.

## Install

```bash
bash deploy/nvflare-vm/install.sh            # Python environment ~/venvs/nvflare, data files in ~/flhub-data
bash deploy/nvflare-vm/request.sh nvf-h1     # this site's private key (stays here) and nvf-h1.request.zip; repeat per site
```

Send each `~/flhub-runtime/nvflare/requests/<site>/<site>.request.zip` and the public key hash that `request.sh` prints to the operator. Put the answer, `<site>.signed.zip`, in `~/flhub-runtime/nvflare/incoming/` and build the startup kits:

```bash
bash deploy/nvflare-vm/install.sh            # refuses another root CA or another key
```

The scripts print `next: …` for a site that has no kit yet. Other directories or sites: the variables at the top of [`common.sh`](common.sh).

## Start

```bash
bash deploy/nvflare-vm/start.sh [site ...]   # default: both sites; waits up to 60 s for each registration
```

A cron watchdog restarts started sites every minute until `stop.sh`. `start.sh` warns when the server name does not resolve or the port does not answer.

## Status

```bash
bash deploy/nvflare-vm/status.sh [site ...]  # one line per site; exit 0 and "status: HEALTHY" when all are connected
```

Logs: `~/flhub-runtime/nvflare/sites/<site>/log.txt` (client), `<site>/<job id>/log.txt` (training) and `sites/watchdog.log`. Known problems: [troubleshooting](../../docs/frameworks/nvflare.md#6-troubleshooting).

## Stop

```bash
bash deploy/nvflare-vm/stop.sh [site ...]    # stops the clients and their watchdog
```
