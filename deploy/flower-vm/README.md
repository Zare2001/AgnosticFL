# deploy/flower-vm

The Flower hospital machine of the reference testbed: two simulated hospitals, each a standard `flower-supernode` that connects out to the operator's SuperLink. Nothing of the hub is installed here; the ClientApp and the training code arrive in the FAB of each run. A real hospital uses a [hospital kit](../hospital-kit/) instead. Background: [Flower guide](../../docs/frameworks/flower.md).

Run every command from the repository root. Every script prints its usage with `--help`; the settings (environment variables with defaults) are listed at the top of [`common.sh`](common.sh).

## Prerequisites

- Ubuntu 24.04 with [uv](https://docs.astral.sh/uv/) and `git`; this repository with its tags (`git fetch --tags`: `install.sh` installs `flhub_core` from the tag `stage1-final`, see `FLHUB_CORE_REF`).
- Outbound TCP to the SuperLink, `<central-host>:9092` ([`deploy/topology.env`](../topology.env); another address: `FLHUB_SUPERLINK=<host>:<port>`).
- With TLS: the operator's CA certificate as `~/flhub-runtime/flower/ca.crt`. Compare its `sha256sum` with the value the operator sent on a second channel. Without that file the scripts connect with `--insecure`.

## Install

```bash
bash deploy/flower-vm/install.sh          # environment, site data, watchdog cron entry; safe to repeat
bash deploy/flower-vm/keygen.sh <site>    # with TLS only, once per site
```

The sites are the `flower` sites of `SITES` in `deploy/topology.env` (on the testbed `flw-h5` and `flw-h6`), with local ports from 9094 up; `FLHUB_FLOWER_NODES="<site>:<local port> ..."` sets others. A site name has lowercase letters, digits and hyphens only. Central also accepts the names of `FLOWER_EXTRA_SITES`. Only the [benchmark sites](../../docs/README.md#terms-used-in-these-pages) have demo data; any other site brings its own data: `<variant>-<site>.csv` for each data variant the runs use (for example `cifar10-iid-st-mary-1.csv`), and `<site>.csv` only for runs that name no variant, in `~/flhub-data`.

`keygen.sh` prints the path and the sha256 of the public key. Send both to the operator, who registers the key (`deploy/central/flower/register_node.sh add <site> <site>.pub --expect-sha256 <hex>`). The private key never leaves this machine.

## Start

```bash
bash deploy/flower-vm/start.sh
```

Starts one supervised SuperNode per site and skips those that already run. It also enables the watchdog, which runs `start.sh` again every minute. A SuperNode whose key is not registered yet retries every 10 s.

## Status

```bash
bash deploy/flower-vm/status.sh
```

Per site: process, connection to the SuperLink, node id; then the watchdog. Exit 0 and `HEALTHY` only when every site is connected. A line that reports a problem names the log to read (`~/flhub-runtime/flower/logs/supernode-<site>.log`) or the command to run; symptoms with cause and fix are in the [guide §6](../../docs/frameworks/flower.md#6-troubleshooting).

## Stop

```bash
bash deploy/flower-vm/stop.sh
```

Stops the SuperNodes with their child processes and disables the watchdog.
