# deploy/central

The central machine of the reference testbed: the hub core, the image registry, and per framework the server and its adapter (`nvflare/`, `vantage6/`, `flower/`). Every script answers `--help`. Background: [guide](../../docs/guide.md#3-deploy-on-your-own-machines), [deployment next to an existing framework server](../../docs/deployment.md).

## Prerequisites

- Ubuntu with [uv](https://docs.astral.sh/uv/), Docker usable without `sudo`, and a checkout of this repository; the scripts name the fix when one is missing.
- Hosts and ports in [`../topology.env`](../topology.env), versions in [`../versions.env`](../versions.env): these two files are the configuration.
- Inbound TCP from the hospital machines only: 8002 (NVFlare), 7601 and 5050 (vantage6 server and image registry), 9092 (Flower).
- The NVFlare server name: `echo "127.0.0.1 flhub-central" | sudo tee -a /etc/hosts`.

## Install

```bash
bash deploy/central/install.sh             # hub environment ~/venvs/hub, dataset, registry, hub-core service
bash deploy/central/nvflare/install.sh     # NVFlare root CA, server and admin kits, relay job
bash deploy/central/vantage6/install.sh    # vantage6 server, algorithm image in the registry
bash deploy/central/flower/install.sh && bash deploy/central/flower/tls.sh   # Flower environment, CA and SuperLink certificate
```

To add a hospital, give it an entry `<site>:<framework>:<data partition>` in `SITES` of [`../topology.env`](../topology.env). A site name is lowercase letters, digits and hyphens, at most 63 characters (for example `st-mary-1`); scripts refuse names that are not listed there. A running framework keeps its old list: afterwards run `stop.sh` and `start.sh` of NVFlare or Flower, or `install.sh` and `start.sh` of vantage6 ([guide, section 3.1](../../docs/guide.md#31-machines)). Then build the hospital's kit and add the site to the run configuration (`configs/stage2/topology.yaml`).

Central makes no hospital credential. Each hospital makes its own and central only approves or registers it: `nvflare/approve.sh`, `vantage6/register_node.sh`, `flower/register_node.sh`. One kit per hospital: `hospital_kits.sh` ([`../hospital-kit/`](../hospital-kit/README.md)).

## Start

```bash
bash deploy/central/start.sh               # hub core and registry
bash deploy/central/nvflare/start.sh
bash deploy/central/vantage6/start.sh
bash deploy/central/flower/start.sh
```

Then train: `python -m hub.orchestrator run --config configs/final.yaml` with `~/venvs/hub`. A changed `flhub_core` reaches every hospital with `rollout.sh`.

## Status

```bash
bash deploy/central/status.sh              # every service and site; exit 0 and "HEALTHY" when all are up (the optional message bus counts)
```

Each framework folder has its own `status.sh`. Run-time state and logs are under `~/flhub-runtime/`; the hub core logs to `journalctl -u flhub-hubcore`. Known problems: [troubleshooting](../../docs/guide.md#8-troubleshooting).

## Stop

```bash
bash deploy/central/flower/stop.sh; bash deploy/central/vantage6/stop.sh; bash deploy/central/nvflare/stop.sh
bash deploy/central/stop.sh                # hub core; --all also stops the registry
```
