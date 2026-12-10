# NVFlare guide

How the hub works with NVFlare: the server-side adapter, the code a hospital runs, and how to set both up next to your own NVFlare server. The protocol between hub and adapter is in [`protocol.md`](../protocol.md); the rules for every hospital client are in [`client-contract.md`](../client-contract.md).

## 1. Summary

The adapter is a small HTTP service next to the NVFlare server. It keeps one long-running NVFlare job alive, the *relay job*. Inside that job, a server workflow (the *relay*) takes each hub round from the adapter and sends it to the hospitals as one standard NVFlare task per hospital. Each reply goes back to the hub as soon as it arrives. Hospitals run NVFlare's standard client; the training code reaches them inside the relay job.

| | |
|---|---|
| Tested version | NVFlare 2.9.0 with the versions of [`deploy/versions.env`](../../deploy/versions.env) |
| Protocol | `flhub/0.2`; also answers `flhub/0.1` callers |
| Correctness | the adapter conformance suite passes, and every run with NVFlare hospitals equals the framework-free simulation with weight difference 0 ([results](../results/README.md)) |
| Hospital code | [`clients/nvflare/client.py`](../../clients/nvflare/client.py), 48 lines, the standard NVFlare Client API loop |
| New training code reaches hospitals | as custom code of the next relay job; no step at the hospital |

Measured on the reference testbed (four virtual machines with 4 vCPU and 31 GiB RAM each, in one data centre; see [the reference testbed](../deployment.md#the-reference-testbed)). On other hardware or networks the values differ; the causes stay the same. More in [cost and efficiency](../cost-and-efficiency.md).

| | On the reference testbed |
|---|---|
| Round time against NVFlare's own FedAvg | −6.5 % with a small CNN, +4.1 % with a 45 MiB model |
| Fixed time per round, time per MiB | 2.23 s, 0.021 s/MiB |
| Bytes on the wire ÷ update size | 1.005 to 1.064 |
| Largest update tested | 512 MiB per hospital; nothing larger was tried on the testbed |
| Hospital crash: detected, recovered | after 33 s, after 74 s, without manual action |

The adapter has 604 code lines.

## 2. How it works

### Components

| Component | Code | Where it runs | Role |
|---|---|---|---|
| NVFlare server | your standard server startup kit | server host | Hospitals connect to it over mutual TLS. The adapter uses its admin port. |
| Adapter service | [`adapters/nvflare/service.py`](../../adapters/nvflare/service.py) | server host, loopback only | Answers the orchestrator and the relay. Keeps the relay job alive (the *keeper*) and watches the hospitals during a round (the *site watcher*). |
| Admin session | [`adapters/nvflare/flare_admin.py`](../../adapters/nvflare/flare_admin.py) | inside the adapter | One reconnecting FLARE API session: list, submit, abort and delete jobs; ask which job each client runs. |
| Relay job builder | [`adapters/nvflare/job.py`](../../adapters/nvflare/job.py) | once, at install | Exports the job folder `flhub-relay` with NVFlare's Job API. |
| Relay workflow | [`adapters/nvflare/relay_controller.py`](../../adapters/nvflare/relay_controller.py) | in the NVFlare server's job process | A `ModelController` that sends one task per hospital and posts each reply back. |
| Hospital client | [`clients/nvflare/client.py`](../../clients/nvflare/client.py) | each hospital, shipped inside the job | Client API loop around `flhub_core.train`. |

[`adapters/nvflare/native.py`](../../adapters/nvflare/native.py) is not part of the hub. It runs NVFlare's built-in FedAvg for the comparison in [cost and efficiency](../cost-and-efficiency.md).

The relay job is built with the standard Job API:

```python
job = FedJob(name="flhub-relay", min_clients=1)
job.set_app_packages(["adapters"])            # the relay runs from the server's installed package
job.to_server(HubRelayController(adapter_url=..., hub_url=...), id="relay")
job.to_clients(ScriptRunner(script="client.py", framework=FrameworkType.NUMPY))
job.to_clients(staging)                        # flhub_core/*.py -> custom/flhub_core/
```

The only custom code in the job is the hospital side: `custom/client.py` and `custom/flhub_core/`. A runnable, commented copy of the server side, with a run in NVFlare's simulator, is in [`examples/nvflare/server/`](../../examples/nvflare/server/).

### One round

1. The orchestrator calls `dispatch` on the adapter with the global model, the training configuration, the sites and a deadline.
2. The adapter fails every site that is not online at once. The other sites go to the relay's queue.
3. The relay fetches the round from the adapter, reads the global model from the hub core and builds one `FLModel`. The training configuration travels in `meta["train_config"]`.
4. The relay sends one NVFlare task per site, with the deadline as the task timeout. One task per site gives per-site results and a per-site cancel.
5. NVFlare streams the weights to the hospital. The hospital trains and returns full weights.
6. For each reply, the relay checks three things: the authenticated NVFlare client name is that site, the weights are full weights, and `num_examples` is positive. It stores the weights in the hub core and reports the result to the adapter. An error reply goes to the hub at once.
7. Every second, the relay asks the adapter which sites the hub still waits for, and cancels the task of every other site.
8. The orchestrator collects the results and aggregates on the hub.

### Sites and the relay job

- The hub's site id is the NVFlare client name, which is also the common name of the client certificate.
- A site is online when it is a live client of the relay job and NVFlare reports that it runs that job. The second check is needed because NVFlare lists a stopped client as connected for minutes.
- The keeper checks every 10 s. It submits the relay job when none runs, and adopts one that already runs (for example after an adapter restart).
- NVFlare does not let a restarted client rejoin a running job. The keeper therefore restarts the relay job when a connected site has been outside it for 15 s and no round is in flight.
- During a round, the site watcher fails a site that has been offline for 30 s. The other sites go on.
- Sites given in `--sites` but not in `--base-sites` are served, but never delay the job start and never block a round.

### The hospital client

The hospital starts NVFlare's standard client with its startup kit. NVFlare runs `custom/client.py` from the relay job in the client's job process. The essential lines, with NVFlare's standard calls and the hub's parts marked:

```python
flare.init()                                         # NVFlare standard
site = flare.get_site_name()                         # NVFlare standard: the client name = hub site id
path = os.environ.get("FLHUB_DATA_PATH") or str(site_path(site))   # hub: the hospital's data file
data = load_site(path)                               # hub

while flare.is_running():                            # NVFlare standard
    global_model = flare.receive()                   # NVFlare standard
    if global_model is None:
        break
    cfg = {"round": global_model.current_round, **global_model.meta.get("train_config", {})}   # hub
    weights, num_examples, metrics = train(global_model.params, data, TrainConfig.from_dict(cfg))   # hub
    flare.send(FLModel(
        params_type=ParamsType.FULL, params=weights, metrics=metrics,
        meta={"num_examples": num_examples,                      # hub: FedAvg weight
              "NUM_STEPS_CURRENT_ROUND": num_examples,           # NVFlare's standard weight key
              "client_code_version": flhub_core.code_version()}, # hub: hash of the training code
    ))
```

A commented copy that runs without an NVFlare deployment is [`examples/nvflare/client/client.py`](../../examples/nvflare/client/client.py).

Data. A hospital holds a CSV file per site, written by `python -m flhub_core.data materialize` and checked by sha256. A data variant is a file `<variant>-<site>.csv` next to `<site>.csv`. The hub selects the variant per run, so a new variant needs a new file at the hospital and no configuration change.

Rollout. `client.py` and `flhub_core` travel in the job's `custom/` folder, so every new version arrives with the next relay job. NVFlare appends `custom/` to the Python path, so a `flhub_core` installed at the hospital would win over the job's copy. A hospital must therefore not install `flhub_core`. The record of what changed at the hospitals during the tests is the [hospital ledger](../results/evidence/hospital-ledger.md).

Your own NVFlare client works with the hub when it does all of this:

- uses the Client API loop (`flare.init`, `flare.receive`, `flare.send`) and exchanges numpy parameters as full weights;
- builds the training configuration as `{"round": model.current_round, **model.meta["train_config"]}` and passes it, with the received parameters, unchanged to `flhub_core.train`;
- replies with the returned weights, `meta["num_examples"]`, `meta["client_code_version"] = flhub_core.code_version()` and the returned metrics;
- loads data with `flhub_core.data.load_site(path)`, so that data variants resolve;
- runs under the NVFlare client name that the hub uses as site id;
- takes `flhub_core` from the job, not from its Python environment;
- leaves threads, seeds and data types to `flhub_core`, so that its update equals the hub's simulation bit for bit.

## 3. Set it up with your own NVFlare server

The hub reuses an NVFlare 2.9 project as it is: the server, its provisioning and the hospitals' startup kits stay unchanged. The hub core and the adapter run on the host of the NVFlare server; another layout has not been tested. In the commands, `<site>` is an NVFlare client name. `nvf-h1` and `nvf-h2` in this repository are the example names of the reference testbed.

1. Server environment. Install the hub and `flhub_core` into the Python environment that runs the NVFlare server: `uv pip install -e ./flhub_core -e .` from a clone of this repository. The server's job process imports the relay from there.
2. Admin identity. The adapter needs the startup kit of an admin user that may submit jobs with custom code and list, abort and delete jobs. The role `lead` is enough. Keep the kit on the server host.
3. Job slot. The relay job runs permanently and takes one of the server's job slots (`max_jobs`). Other jobs can run next to it.
4. Hub core and adapter. Start the hub core, export the relay job and start the adapter:

   ```bash
   python -m adapters.nvflare.job --out <jobs dir> --min-clients 1
   python -m adapters.nvflare.service --admin-kit <admin kit dir> \
       --job-dir <jobs dir>/flhub-relay --sites <site>,<site>,...
   ```

   The job builder copies `clients/nvflare/client.py` and `flhub_core/` from the clone, so keep the install of step 1. Use the NVFlare client names as site ids in the orchestrator's run configuration.
5. Hospitals. No new credentials and no new software. Each hospital needs torch, numpy and safetensors next to NVFlare, in the versions of [`deploy/versions.env`](../../deploy/versions.env) for bit-exact results, and no installed `flhub_core`. It places its data file at `$FLHUB_DATA_DIR/<site>.csv` or sets `FLHUB_DATA_PATH` in the client's environment.
6. Check. The adapter's `discover` must list every site as `online`. Then run a few rounds and compare each site's `client_code_version` in the round records (`rounds/rNNNN.json`) with the hub's. The orchestrator warns when they differ; with `strict_code_version: true` in the run configuration it rejects such updates.

The conformance suite (`pytest tests/conformance --adapter http://127.0.0.1:8811`) compares every returned update with local training on the project's benchmark data. It tests the adapter with test clients that carry the benchmark site names, not your real hospitals.

If you have no NVFlare server yet, the repository's scripts build a complete one. [`deploy/central/README.md`](../../deploy/central/README.md) covers the server host and [`deploy/nvflare-vm/README.md`](../../deploy/nvflare-vm/README.md) a hospital machine. They take host addresses and ports from [`deploy/topology.env`](../../deploy/topology.env) (`FLHUB_CENTRAL_IP`, `FLHUB_CENTRAL_HOSTNAME`, `NVFLARE_FL_PORT`, `SITES`), so set your own values there. A site name may use lowercase letters, digits and `-`; its NVFlare organisation is the name with `-` replaced by `_` (the testbed's `nvf-h<N>` keep `hospital<N>`). The scripts accept a site of `SITES` or of `NVF_EXTRA_SITES` on the central machine. Demo data exists only for the [benchmark sites](../README.md#terms-used-in-these-pages); any other site brings its own data: `<variant>-<site>.csv` for each data variant the runs use (for example `cifar10-iid-st-mary-1.csv`), and `<site>.csv` only for runs that name no variant. A single hospital can also use a self-contained kit: [`deploy/hospital-kit/README.md`](../../deploy/hospital-kit/README.md).

Credentials in those scripts follow NVFlare's distributed provisioning (`nvflare cert` and `nvflare package`):

- The operator holds the root CA and the keys of the server and of the adapter's admin user, nothing else.
- Each hospital makes its own key and a certificate request, and sends the operator the request with the hash of its public key. The key never leaves the hospital.
- The operator signs the request only if the hash matches, and returns the certificate with the root CA certificate.
- The hospital builds its startup kit itself and checks the root CA against the fingerprint that the operator published.
- A new hospital follows the same steps. The running server needs no restart.

Two NVFlare 2.9.0 details matter if you provision yourself. `nvflare cert init --org` writes a CA subject that `nvflare cert approve` does not repeat as issuer, so the certificate chain does not verify; run `cert init` without `--org`. Startup kits enforce a class allow-list that jobs with custom code bypass; a server workflow without custom code is held to it.

## 4. Configuration

Ports. Only the first one must be reachable by the hospitals.

| Port (default) | Set in `deploy/topology.env` as | Listens on | Used by |
|---|---|---|---|
| 8002 | `NVFLARE_FL_PORT` | all interfaces | hospital clients, mutual TLS |
| 8003 | `NVFLARE_ADMIN_PORT` | all interfaces; close it in your firewall | the adapter (FLARE API) |
| 8811 | `ADAPTER_NVFLARE_PORT` | loopback | orchestrator and relay |
| 8800 | `HUB_CORE_PORT` | loopback | adapter and relay (model storage) |

The NVFlare server listens on all interfaces unless its name in the project file is `localhost`. Hospitals must resolve that server name (`FLHUB_CENTRAL_HOSTNAME`), through DNS or `/etc/hosts`.

Programs:

```bash
python -m adapters.nvflare.job --out <jobs dir> [--adapter-url http://127.0.0.1:8811] [--hub-url http://127.0.0.1:8800] [--min-clients 1]
python -m adapters.nvflare.service --admin-kit <admin kit dir> --job-dir <jobs dir>/flhub-relay \
    [--port 8811] [--sites <site>,...] [--base-sites <site>,...] [--hub-url ...]
```

Other settings:

| Setting | Where | Default |
|---|---|---|
| Server-side script settings (`NVF_*`: runtime directory, sites, project name) | [`deploy/central/nvflare/common.sh`](../../deploy/central/nvflare/common.sh), overridable in the environment | see the file |
| Hospital-side script settings (`NVF_*`, `FLHUB_DATA_DIR`) | [`deploy/nvflare-vm/common.sh`](../../deploy/nvflare-vm/common.sh), overridable in the environment | see the file |
| Hospital data file | `FLHUB_DATA_PATH`, else `$FLHUB_DATA_DIR/<site>.csv` | `~/flhub-data/<site>.csv` |
| Keeper and watcher timing | constants at the top of [`service.py`](../../adapters/nvflare/service.py) | 10 s keeper period, 15 s before a rejoin restart, 30 s offline before a site fails |
| Task timeout | the `deadline_s` of the hub's dispatch | per run configuration |
| Delay before a client asks for its next task | NVFlare job setting `server.task_request_interval` | 2 s |
| Chunk size of streamed weights | NVFlare application setting `np_download_chunk_size` | 2 MiB |
| Largest streamed object, stream timeouts | NVFlare `comm_config.json` (`streaming_max_blob_size`, `streaming_read_timeout`) | 4 GiB, 300 s |
| Server job store | `local/resources.json` in the server kit | `/tmp/nvflare/jobs-storage`; the repository's provisioning moves it into its runtime directory |

On the reference testbed, no NVFlare setting had to be changed for updates up to 512 MiB, the largest size tried.

## 5. Limits and known issues

### Limits of NVFlare 2.9.0

These hold on any hardware. Times in this table are settings in the code, not measurements.

| Limit | Cause | What to do |
|---|---|---|
| 1. A crash of one training process ends the round for every NVFlare site | NVFlare fails the whole job when one client's job process exits with an error; there is no setting for it. An exception in `client.py` has the same effect. | Nothing: the keeper submits a new relay job and the hub retries the round. |
| 2. A restarted client rejoins only through a restart of the relay job | NVFlare does not readmit a client into a running job. The keeper restarts the job only while no round is in flight. | Nothing in most runs. If rounds follow each other without a pause and the run allows missing sites (`min_sites`), the site stays out until the hub pauses. |
| 3. A relay-job restart takes every NVFlare site offline for a short time | all sites share one relay job | Plan for it, or see the future work linked below (one relay job per hospital). |
| 4. A cancelled task is not aborted at the hospital | NVFlare ends the task on the server only. The hospital finishes its training, the late result is dropped, and its next task waits until then. | Set deadlines with slow sites in mind. |
| 5. A round cannot be shorter than the task request interval plus the transfer | the server tells each client to wait `task_request_interval` (default 2 s) before it asks for its next task | Lower the interval in the job settings if latency matters (section 4). |
| 6. Jobs stay `RUNNING` in the job store after an abrupt server stop | NVFlare does not mark them as ended | Nothing for the hub: the keeper ignores or deletes such entries. Other tools that count active jobs must do the same. |
| 7. NVFlare lists a dead client as connected for minutes | the server's client list is updated late | Nothing: the adapter asks each client directly, and the site watcher fails a site after 30 s offline (a setting, section 4). |
| 8. The relay uses two internal NVFlare interfaces | `BaseModelController._prepare_task`, and a wrapper around the task's result callback to see error replies | Check both when you upgrade NVFlare. |

No size limit of NVFlare was reached. Its setting for the largest streamed object is 4 GiB (section 4).

### Measured on the reference testbed

Measured on the reference testbed (four virtual machines with 4 vCPU and 31 GiB RAM each, in one data centre; see [the reference testbed](../deployment.md#the-reference-testbed)). On other hardware or networks the values differ; the causes stay the same.

| What | Value on the testbed | What it depends on |
|---|---|---|
| Largest update tested | 512 MiB per hospital and direction, 15.5 s per round; nothing larger was tried | time: network speed and CPU; memory below |
| Memory at 512 MiB | one hospital training process 2.1 GiB; relay job process on the server 3.7 GiB | update size (several copies are held during a transfer) |
| Shortest round with a small model | about 2.5 s | the 2 s task request interval (limit 5), plus transfer and training |
| Sites offline during a relay-job restart (limit 3) | about 15 to 30 s | start time of the NVFlare job process; the keeper's timing settings |
| Restarted hospital back in training (limit 2) | after about 50 s | the keeper's timing settings; time to start a job |
| Dead hospital seen by the adapter's own check (limit 7) | within about 1 s | network round trip to the server |
| Hospital crash during a round | site failed after 33 s, round done 74 s after the crash | the 30 s offline setting; job restart time; training time |

To measure your own values, run the payload-size configurations in [`configs/stage2/e4a/`](../../configs/stage2/e4a/) (see [reproducing results](../reproducing-results.md)) and record memory with [`deploy/nvflare-vm/experiments/sysmon.sh`](../../deploy/nvflare-vm/experiments/sysmon.sh).

Not supported with any framework: secure aggregation, differential privacy and GPUs; see the [support matrix](../support-matrix.md). What would lift the limits above, and the reports for the NVFlare project, are in [limitations and future work](../limitations-and-future-work.md).

## 6. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `nvflare provision` exits with `INVALID_ARGS` on `org: hospital-1` | organisation names allow only letters, digits and `_` | use `hospital1` |
| The server listens on `127.0.0.1:8002` only | the server name `localhost` binds the loopback interface | use another server name and resolve it on every host |
| A hospital does not register within 60 s | often the hospital does not resolve the server name, or the port is closed | add the name to DNS or `/etc/hosts` (`start.sh` of the hospital scripts warns about it) |
| Hospitals run a local file instead of the job's `custom/client.py` | the job was built with an absolute script path | build the job with a relative path ([`job.py`](../../adapters/nvflare/job.py) does) |
| The exported job has no `custom/client.py` | the export ran in another directory than the script | export in the script's directory ([`job.py`](../../adapters/nvflare/job.py) does, and checks) |
| `ComponentNotAuthorized` when submitting a job | a server workflow without custom code is held to the kit's class allow-list | ship the workflow as custom code |
| A stopped hospital is still listed as connected by NVFlare | the server keeps dead clients for minutes | none needed: the adapter's own check reports it offline |
| A restarted hospital does not train at once | NVFlare does not readmit a client into a running job | none needed: the keeper restarts the relay job between rounds (about 50 s on the reference testbed) |
| `client_code_version` shows an old `flhub_core` after a new relay job | an installed `flhub_core` wins over the job's copy | remove it from the hospital's Python environment and restart the client |
| Sites are offline for minutes after a server restart | the job store kept the old relay job as `RUNNING` | none needed: the keeper removes or ignores it and submits a new job |
| `POST /relay/result` returns 404 in the adapter log | the hub had already dropped the task (cancel or deadline) | expected; the late result is ignored |
| `startup/stop_fl.sh` waits for a key press | the kit's stop script is interactive | create the file `shutdown.fl` in the kit directory (the repository's `stop.sh` does) |
| The client log warns `posix_spawn ... falling back to subprocess` | NVFlare's process launcher | harmless |
