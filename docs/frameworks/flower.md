# Flower guide

How the hub trains across the hospitals of a [Flower](https://flower.ai) federation, and how to connect it to a Flower server that you run yourself. The part of the client contract that is the same for every framework is in [client-contract.md](../client-contract.md); the protocol between the hub and its adapters is in [protocol.md](../protocol.md). The site names `flw-h5` and `flw-h6` in this guide are the example hospitals of the reference testbed. Use your own names wherever a command shows `<site>`.

## 1. Summary

| | |
|---|---|
| Tested version | Flower (`flwr`) 1.39.0 with the versions pinned in [`deploy/versions.env`](../../deploy/versions.env) |
| Server side | the Flower adapter [`adapters/flower/service.py`](../../adapters/flower/service.py) and the relay [`server_app.py`](../../clients/flower/flhub_flower/server_app.py), a ServerApp inside one long-lived Flower run |
| Hospital side | the standard `flower-supernode` and the ClientApp [`client_app.py`](../../clients/flower/flhub_flower/client_app.py), which calls `flhub_core.train` |
| New training code reaches hospitals | inside the app bundle (FAB) of the relay run; no hospital step and no restart |
| Transport security | TLS with the operator's own CA, and SuperNode authentication with a key pair that each hospital makes itself (§3.3) |
| Status | the adapter conformance suite passes 13 of 13 checks; every real run equals the framework-free simulation with a weight difference of 0.0 ([results](../results/README.md)) |

Measured on the reference testbed; see section 5. On other hardware the values differ. All measurements with their sources are in [cost-and-efficiency.md](../cost-and-efficiency.md):

| | On the reference testbed |
|---|---|
| Adapter code / hospital code | 553 lines / 75 lines |
| Hospital steps per new version of the training library | 0 steps, 0 restarts |
| Round time against Flower's own FedAvg | −20.3 % with a small model, +9.8 % with a 45 MiB update |
| Fixed cost per round, cost per MiB | 5.48 s, 0.0612 s/MiB |
| Bytes on the wire ÷ update size | 1.002–1.005 |
| Largest update tested | 512 MiB per site and direction; nothing larger was tried |

## 2. How it works

Flower terms used here:

- SuperLink: the Flower server process. Hospitals connect to its Fleet API.
- SuperNode: the Flower client process at a hospital. It connects out to the SuperLink.
- ServerApp and ClientApp: the server-side and hospital-side code of one Flower run.
- FAB (Flower App Bundle): the package with that code. A SuperNode fetches it with the run.
- Relay: the hub's ServerApp. It forwards the hub's rounds to the hospitals as standard Flower messages.

### 2.1 Server side

| Component | Process | Code |
|---|---|---|
| SuperLink | `flower-superlink` | Flower |
| Relay | `flwr-serverapp`, started by Flower for the relay run | [`server_app.py`](../../clients/flower/flhub_flower/server_app.py) |
| Flower adapter | `python -m adapters.flower.service` | [`service.py`](../../adapters/flower/service.py), built on [`RelayAdapter`](../../adapters/common/relay.py) |
| Hub core | `python -m hub.core` | [`hub/`](../../hub/) |

All of these run on the operator's machine, next to the hub. A Flower server workflow must run inside a Flower run. The adapter therefore submits one run with `flwr run` and keeps it alive; the adapter itself stays outside Flower. The relay uses only Flower's public `Grid` API. An annotated copy of the server side is in [`examples/flower/server/`](../../examples/flower/server/).

One round:

1. The orchestrator calls `dispatch` on the adapter. The adapter queues a job: round, sites, the reference to the global model, the training configuration and the deadline.
2. The relay polls the adapter for the job and fetches the global weights from the hub core.
3. The relay sends one TRAIN message to each site's SuperNode. The message carries the weights (`"arrays"`) and the configuration (`"config"`); its time to live is the round deadline.
4. Each SuperNode pulls its message, fetches the FAB if it does not have it, and starts a fresh `flwr-clientapp` process that runs the ClientApp (§2.2).
5. The relay pulls the replies every second. It stores each site's weights in the hub core and reports the site's result, or its error, to the adapter at once.
6. The adapter turns the results into envelopes. The orchestrator collects them, also partially, and can cancel single sites.

Site identity. A ServerApp cannot read a SuperNode's node config, so the relay asks. Every 5 s it reads the online nodes and sends a standard QUERY message to each node it does not know; the ClientApp answers with its site id. The adapter lists mapped sites as `online`, registered but unmapped sites as `offline`, and every site as `unknown` while no relay is alive.

Relay lifecycle:

- At start the adapter copies `clients/flower` and the `flhub_core` package into one FAB directory and submits it with `flwr run`.
- The relay sends a beat every 5 s. After 20 s without one the adapter fails the rounds in flight and submits a new run; the hub retries the round.
- A restarted adapter on the same commit builds the same FAB, and the running relay attaches to it again. When the adapter stops, it ends the relay run.
- `curl http://127.0.0.1:8813/relay/status` shows whether the relay is alive, its run id and the version of `flhub_core` it carries.

### 2.2 Hospital side

A hospital runs only standard Flower software:

- the standard `flower-supernode`, started with the SuperLink's address and a node config that names the site and its data file (§3.2);
- the ClientApp from the run's FAB, with the `flhub_core` package that the adapter puts into the same FAB;
- a Python environment with `flwr`, torch, numpy and safetensors at the pinned versions. Flower does not install FAB dependencies at a hospital.

The same FAB also carries the relay. A SuperNode loads only the `clientapp` entry of the FAB's [`pyproject.toml`](../../clients/flower/pyproject.toml), so the relay is never imported at a hospital.

The training handler `@app.train()` in [`client_app.py`](../../clients/flower/flhub_flower/client_app.py) is the whole hospital-side integration: it reads the weights and the configuration from the message, calls `flhub_train`, and replies with the new weights, the metrics and the site information.

Everything except the call to `flhub_train` is the Message API pattern of any Flower ClientApp. `flhub_train` is `flhub_core.train`, the training code that every framework runs unchanged. [`records.py`](../../clients/flower/flhub_flower/records.py) converts the weights to and from Flower's `ArrayRecord` without renaming or reordering; float32 values arrive bit-exact. A commented copy to start from is [`examples/flower/client/client_app.py`](../../examples/flower/client/client_app.py).

Your own Flower client must:

1. be a standard `ClientApp`, named as `clientapp` in the FAB's `pyproject.toml`;
2. read the weights from `"arrays"` and the configuration from `"config"`, and pass the configuration unchanged to `flhub_core.train`;
3. train only through `flhub_core.train(weights, load_site(data_path), config)`, never with its own loop;
4. reply with `"arrays"` (same names, same order, float32), `"metrics"` (`num-examples` plus every metric `flhub_core.train` returns) and `"site-info"` (`site-id`, `client-code-version`);
5. answer the QUERY message in `@app.query()` with its `site-id`;
6. read `site-id` (required) and `data-path` (optional) from the SuperNode's `--node-config`;
7. import nothing from the hub: only `flwr`, `flhub_core` and numpy.

Data. `data-path` points to the site's CSV file in the layout of [client-contract.md](../client-contract.md); without it the client reads `$FLHUB_DATA_DIR/<site>.csv` (default `~/flhub-data`). If a round names a `data_variant`, `flhub_core.train` reads `<variant>-<site>.csv` from the same directory. No restart is needed to switch.

Rollout. Each `flwr-clientapp` process puts the unpacked FAB first on its import path, so the `flhub_core` inside the FAB wins over any installed copy. To ship a new version, restart the adapter on the new commit: `bash deploy/central/flower/restart.sh adapter`. Connected SuperNodes fetch the new FAB with the next message. `flhub_core` must stay pure Python without data files, and a FAB may not exceed 10 MiB.

## 3. Set it up with your own Flower server

A running Flower federation needs two changes: one node-config entry per SuperNode, and the hub package in the environment from which the SuperLink starts its ServerApps. The adapter talks to the SuperLink as an ordinary Flower user. General deployment of the hub is in [deployment.md](../deployment.md).

Requirements:

- a Flower 1.39 SuperLink (other versions are not tested);
- the hub core and the adapter on a host that reaches the SuperLink's HTTP API, the one `flwr run` uses. Only the SuperLink's own host was tested;
- at each hospital: `flwr`, torch, numpy and safetensors at the versions of [`deploy/versions.env`](../../deploy/versions.env). Bit-identical training needs the same torch version everywhere.

### 3.1 Server side

1. Install one environment with `flwr`, torch (CPU), `flhub_core` and the hub package; [`deploy/central/flower/install.sh`](../../deploy/central/flower/install.sh) has the commands. The SuperLink must find `flwr-serverapp` of this environment on its `PATH`, because the relay imports `adapters.common`.
2. Add a connection for the adapter to `$FLWR_HOME/config.toml`. Use the address of your SuperLink's HTTP API:

   ```toml
   [superlink]
   default = "flhub"

   [superlink.flhub]
   address = "127.0.0.1:9093"
   root-certificates = "<CA certificate file>"   # without TLS: insecure = true
   ```

3. Start the SuperLink with `--database <file>`, so that it keeps node ids across a restart. If the FAB's dependencies are already installed, add `--disable-runtime-dependency-installation`; the default (install at run time) was not tested.
4. Start the hub core and the adapter from the repository checkout:

   ```bash
   python -m hub.core --port 8800
   python -m adapters.flower.service --sites <site> [<site> ...] --hub http://127.0.0.1:8800 \
       --flwr-home <directory with config.toml> --connection flhub
   ```

5. The adapter waits 15 s for a relay that is still running, then submits the relay run. `curl -s http://127.0.0.1:8813/relay/status` must show `"relay_alive": true`.

The scripts in [`deploy/central/flower/`](../../deploy/central/flower/) do these steps for the reference testbed ([README](../../deploy/central/README.md)); `start.sh` there shows the complete SuperLink command.

### 3.2 Hospital side

1. Give each SuperNode a site id and restart it once. The id must be unique and must be in the adapter's `--sites`:

   ```bash
   flower-supernode --root-certificates ca.crt --auth-supernode-private-key <key file> \
       --superlink <central-host>:9092 --port 9094 \
       --node-config "site-id='<site>' data-path='<data file>'"
   ```

2. Put the site's data at that path, plus the variant files if your runs use data variants.
3. Nothing else. The ClientApp and `flhub_core` arrive in the FAB.

SuperNodes that accept only signed FABs (`--trusted-entities`) need a signed hub FAB; this was not tested. The scripts accept any site name of lowercase letters, digits and hyphens that is a Flower site of `SITES` in [`deploy/topology.env`](../../deploy/topology.env) or of `FLOWER_EXTRA_SITES` on the central machine. Demo data exists only for the [benchmark sites](../README.md#terms-used-in-these-pages); any other site brings its own data: `<variant>-<site>.csv` for each data variant the runs use (for example `cifar10-iid-st-mary-1.csv`), and `<site>.csv` only for runs that name no variant. The testbed's hospital machine is in [`deploy/flower-vm/`](../../deploy/flower-vm/README.md); a single hospital can use a [hospital kit](../../deploy/hospital-kit/README.md).

### 3.3 Credentials

With TLS the hospitals own their keys, and nothing secret travels.

| Who | Does | Command in this repository |
|---|---|---|
| operator, once | makes a CA and the SuperLink certificate; the private keys stay on the operator's machine | `bash deploy/central/flower/tls.sh` |
| hospital, once | makes its SuperNode key pair (ECDSA P-384); the private key never leaves the hospital | `bash deploy/flower-vm/keygen.sh <site>`, or a kit's `./install.sh` |
| hospital | sends `<site>.pub` and its sha256 to the operator | any channel; the key is public |
| operator | checks the sha256 and registers the key with the SuperLink | `bash deploy/central/flower/register_node.sh add <site> <site>.pub --expect-sha256 <hex>` |
| operator | sends `ca.crt` and its sha256; the hospital compares the hash with one received on a second channel | any channel; the certificate is public |

The SuperLink refuses a SuperNode with an unregistered key, without a key, with `--insecure`, or with another CA. A removed key is never accepted again: a hospital that rotates makes a new key pair, and the operator registers it with `--replace`.

The SuperLink authenticates a key, not a site name. `register_node.sh` therefore records which node id belongs to which site in a file, the adapter gets that file with `--node-map`, and the relay accepts a node for a site only with that site's registered node id. Without TLS (`FLOWER_TLS=0`) there is no such check.

### 3.4 Verify

The conformance suite compares every site's returned weights with a local run of the same training. It can rebuild only the benchmark data, so it accepts only the example sites. Connect two test SuperNodes as `flw-h5` and `flw-h6` with the benchmark data (`python -m flhub_core.data materialize --sites flw-h5 flw-h6`) and run:

```bash
pytest tests/conformance --adapter http://127.0.0.1:8813 --sites flw-h5 flw-h6 \
    --restart-cmd 'bash deploy/central/flower/restart.sh adapter'
```

For real hospitals, each site's `client_code_version` is in the round records of a run. With `strict_code_version: true` in the run configuration, an update from another `flhub_core` version fails the round.

## 4. Configuration

Ports. The numbers are the defaults of [`deploy/topology.env`](../../deploy/topology.env):

| Port | Where | Open to | Used by |
|---|---|---|---|
| 9092 (`FLOWER_FLEET_PORT`) | operator's machine | the hospitals | SuperNodes; the only port a hospital needs to reach |
| 9093 (`FLOWER_CONTROL_PORT`) | operator's machine | local only | `flwr run` and the relay |
| 8813 (`ADAPTER_FLOWER_PORT`) | operator's machine | local only | the orchestrator and the relay |
| 8800 (`HUB_CORE_PORT`) | operator's machine | local only | the adapter and the relay |
| 9094, 9095 | hospital | local only | each SuperNode's own `--port`; two SuperNodes on one host need two ports |

Adapter options (`python -m adapters.flower.service --help`):

| Option | Default | Meaning |
|---|---|---|
| `--host`, `--port` | `127.0.0.1`, `8813` | where the adapter listens |
| `--sites` | `flw-h5 flw-h6` | the site ids this adapter serves |
| `--hub` | `$FLHUB_HUB_URL` or `http://127.0.0.1:8800` | the hub core |
| `--app-dir`, `--core-dir` | `clients/flower`, `flhub_core/src/flhub_core` | what goes into the FAB |
| `--flwr-home`, `--connection` | `~/flhub-runtime/flower/flwr-home`, `flhub` | the `config.toml` and the connection in it |
| `--node-map` | none | with SuperNode authentication: the file that lists `site node_id key_sha256` per registered hospital (§3.3) |

Script settings. The scripts read addresses and ports from [`deploy/topology.env`](../../deploy/topology.env) (`FLHUB_CENTRAL_IP`, `FLOWER_FLEET_PORT`) and versions from [`deploy/versions.env`](../../deploy/versions.env). Environment variables override them; the complete lists are at the top of [`deploy/flower-vm/common.sh`](../../deploy/flower-vm/common.sh) and [`deploy/central/flower/common.sh`](../../deploy/central/flower/common.sh):

| Variable | Read by | Meaning |
|---|---|---|
| `FLHUB_SUPERLINK` | `deploy/flower-vm/` | the SuperLink's Fleet API, `<host>:<port>` |
| `FLOWER_TLS` | both sides | `1`: TLS and SuperNode authentication; `0`: `--insecure`. Default: `1` once the certificate exists |
| `FLHUB_FLOWER_NODES` | `deploy/flower-vm/` | `<site>:<local port>` for each SuperNode on the machine |
| `FLHUB_FLOWER_SITES` | `deploy/central/flower/` | the sites the adapter serves |

Run settings that matter for Flower are in the orchestrator's run configuration: `deadline_s` (the relay uses it as the message's time to live), `round_retries`, and `participation`. No Flower setting had to change to carry 512 MiB updates on the reference testbed.

## 5. Limits and known issues

Limits of Flower 1.39.0. They hold on any hardware:

| Limit | Cause | What to do |
|---|---|---|
| One gRPC message holds at most 2 GiB − 1 B | a constant in Flower | Nothing: Flower sends arrays in 5 MiB chunks, so this does not cap the model size. |
| A FAB holds at most 10 MiB, Python and text files only | Flower's packaging rules | Keep `flhub_core` pure Python without data files. |
| Every message starts a fresh `flwr-clientapp` process | Flower's design, in both isolation modes | Nothing; it is most of the fixed time per round. |
| A run ends when the SuperLink stops and is not restarted | Flower's design | Nothing: the adapter submits a new relay run after 20 s without a beat, and the hub retries the round. |
| The SuperLink database keeps its largest size | SQLite keeps freed pages | `bash deploy/central/flower/purge.sh` between runs; it restarts the SuperLink briefly. |
| A SuperLink without `--database` forgets its SuperNodes at a restart, and they stop themselves | node ids are kept in memory only | Use `--database` and supervise the SuperNodes; [`supernode.sh`](../../deploy/flower-vm/supernode.sh) restarts one after 10 s. |
| A node counts as offline only after 60 s without a heartbeat | Flower's heartbeat settings | Nothing: the relay reads the node list every 5 s and fails a lost site alone. |
| A reply that is ready after the round deadline is dropped at the hospital | the message's time to live is the deadline | Give slow sites a longer `deadline_s`. |

Measured on the reference testbed (four virtual machines with 4 vCPU and 31 GiB RAM each, in one data centre; see [the reference testbed](../deployment.md#the-reference-testbed)). On other hardware or networks the values differ; the causes stay the same.

| What | Value on the testbed | What it depends on |
|---|---|---|
| Largest update tested | 512 MiB per site and direction; nothing larger was tried, because the server's disk was too small for the next size | disk on the server, memory at the hospitals |
| Fixed time per round, time per MiB of update | about 5.5 s, 0.0612 s | CPU speed (start of the ClientApp process); network and disk speed |
| SuperLink database | about 4 × the update size with two sites | update size, number of sites |
| Hospital memory with 512 MiB updates | 7,723 MiB for two sites on one machine | update size, sites per machine |
| Time to detect a dead SuperNode | 20–26 s; a crashed ClientApp alone: about 58 s | Flower's heartbeat settings, the relay's 5 s check |
| Sites tested | 4 Flower sites on one machine, 12 sites in total; nothing larger was tried | CPU and memory per machine |

To measure your own values, run the update-size configurations in [`configs/stage2/e4a/`](../../configs/stage2/e4a/) and sample memory with [`deploy/flower-vm/experiments/sysmon.sh`](../../deploy/flower-vm/experiments/sysmon.sh).

The changes made on the hospital machine during the tests are in the [hospital ledger](../results/evidence/hospital-ledger.md): none of them changed hospital-executed code. Ideas for Flower itself and open work are in [limitations and future work](../limitations-and-future-work.md).

## 6. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `flower-superexec`, `flwr-serverapp` or `flwr-clientapp` not found | Flower starts them by bare name. | Put the environment's `bin` directory on `PATH` for the SuperLink and the SuperNodes. |
| A SuperNode exits with `[code: 2004] Failed to activate SuperNode` | Its public key is not registered, or was replaced. | `register_node.sh list` on the operator's machine; register the hospital's `.pub`. |
| `[code: 2001] SuperNode authentication is enabled` | The SuperNode was started without `--auth-supernode-private-key`. | Start it with its key (`FLOWER_TLS=1`). |
| `SSL_ERROR_SSL ... WRONG_VERSION_NUMBER`, or `Connection attempt failed` with `--insecure` | One side uses TLS and the other does not. | Use the same `FLOWER_TLS` on both sides. |
| `CERTIFICATE_VERIFY_FAILED` | The SuperNode's `--root-certificates` is not the CA that signed the SuperLink's certificate. | Use the operator's `ca.crt` and compare its sha256. |
| A site stays offline although its SuperNode is connected | The relay refused it: its node id is not the one registered for that site. | `register_node.sh list`; register the site's key again. |
| A round fails with `CLIENT_APP_CRASHED` | The ClientApp process died; Flower reports it when its heartbeat expires. | The hub retries the round; check the hospital's memory and CPU. |
| SuperNode logs show `NoObjectInStoreError` or `Failed to push reply message` | The ClientApp finished after the round deadline. | Harmless; give slow sites a longer `deadline_s`. |
| Where is the relay's log? | It is the log of a Flower run. | `FLWR_HOME=<runtime>/flwr-home flwr log <run-id> flhub --show`; the run id is in `/relay/status`. |
