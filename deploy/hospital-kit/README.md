# deploy/hospital-kit

The scripts inside a hospital kit. The operator builds one archive per hospital with [`../central/hospital_kits.sh`](../central/hospital_kits.sh); it holds these scripts, the framework's part (`nvflare.sh`, `vantage6.sh` or `flower.sh`), the operator's public material and its own README. A kit runs without this repository and holds no private key. Background: [guide, section 7](../../docs/guide.md#7-for-hospitals-your-kit).

## Prerequisites

- Linux x86_64 with bash and curl, and outbound TCP to the operator on the framework's port; vantage6 needs Docker usable without `sudo`. `install.sh` asks for `sudo` once: NVFlare for a line in `/etc/hosts`, vantage6 for Docker's registry setting.
- The kit archive from the operator: `tar -xzf <site>.tgz && cd flhub-<site>`.

## Install

```bash
./install.sh         # the framework's standard client in ./venv, and this hospital's own key or certificate request
./prepare_data.sh    # demo data only; real data: your own files in ~/flhub-data
```

Demo data exists only for the testbed's site names. For any other name, `prepare_data.sh` says so: put this hospital's own file for each data variant the runs use in `~/flhub-data/<variant>-<site>.csv` (the message names the file; format in [the client contract](../../docs/client-contract.md)).

`install.sh` prints what to send to the operator (a certificate request, a public key or a node key) and what to do with the answer.

## Start

```bash
./start.sh           # starts the client and waits until it is connected
```

## Status

```bash
./status.sh          # HEALTHY = running and connected, plus your data files
```

## Stop

```bash
./stop.sh
```
