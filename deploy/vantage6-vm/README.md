# deploy/vantage6-vm

The vantage6 hospital machine of the reference testbed: the standard vantage6 nodes of the hospitals `v6-h3` and `v6-h4`, in Docker. The training code comes inside the algorithm image a node pulls for each task; nothing of the hub is installed here. Every script answers `--help`. Background: [vantage6 guide](../../docs/frameworks/vantage6.md).

## Prerequisites

- Ubuntu (tested on 22.04 and 24.04) with [uv](https://docs.astral.sh/uv/), Docker that your user may use (`sudo usermod -aG docker $USER`, then log in again), `sudo` rights (`install.sh` adds the registry to Docker's settings) and a checkout of this repository; hosts, ports and versions come from [`../topology.env`](../topology.env) and [`../versions.env`](../versions.env).
- This VM's hospitals are the vantage6 entries of `SITES` in [`deploy/topology.env`](../topology.env) (testbed: `v6-h3`, `v6-h4`); `make_key.sh` also accepts a site of `V6_EXTRA_SITES`. A name is lowercase letters, digits and hyphens. The [benchmark sites](../../docs/README.md#terms-used-in-these-pages) get their data from `install.sh`. Any other site brings its own data in `~/flhub-data`, before `install.sh`: `<variant>-<site>.csv` for each data variant the runs use (for example `cifar10-iid-st-mary-1.csv`), and `<site>.csv` only for runs that name no variant.
- The vantage6 server (port 7601) and the Docker registry (port 5050) of the central machine reachable.
- To send keys with `make_key.sh`: the testbed's message bus ([`tools/`](../../tools/README.md): token in `~/.flhub/secrets.env`, role `vantage6` in `~/.flhub/role`). Without the bus, use `make_key.sh <site> --no-send` and give the key file to the operator over a secure channel.

## Install

Each hospital makes its own node API key; the operator registers it.

```bash
bash deploy/vantage6-vm/make_key.sh v6-h3                  # makes the key (stays here, mode 600), sends it encrypted to the operator, prints fp=<fingerprint>; repeat per site
bash deploy/vantage6-vm/make_key.sh v6-h3 --confirm <fp>   # after the operator reports "registered ... fp=<fp>"; repeat per site
bash deploy/vantage6-vm/install.sh                         # node CLI ~/venvs/v6, node image, data files in ~/flhub-data, node configurations, watchdog
```

The operator registers a key with `deploy/central/vantage6/register_node.sh <site> <key file> --fingerprint <fp>`. `install.sh` uses only confirmed keys and lists the key steps that are still open. A new key later: `make_key.sh <site> --rotate`, then the same steps and a restart of the node.

## Start

```bash
bash deploy/vantage6-vm/start.sh             # every site of SITES; waits up to 90 s for each connection
```

A cron watchdog starts the nodes again every minute until `stop.sh`. After new data files in `~/flhub-data/` (`<variant>-<site>.csv`): `install.sh`, `stop.sh`, `start.sh`.

## Status

```bash
bash deploy/vantage6-vm/status.sh            # one line per node; exit 0 when every site of SITES is connected
```

Logs: `docker logs --tail 50 vantage6-<site>-user` (node) and `~/flhub-runtime/vantage6/watchdog.log`. Known problems: [troubleshooting](../../docs/frameworks/vantage6.md#6-troubleshooting).

## Stop

```bash
bash deploy/vantage6-vm/stop.sh              # stops every site of SITES and the watchdog
```
