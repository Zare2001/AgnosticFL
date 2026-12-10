# Adding a framework

How to connect a fourth federated-learning framework to the hub. You write three things; the hub itself does not change.

| You write | Where it goes | Size in the three existing frameworks |
|---|---|---|
| an adapter: a small service next to the framework's server that speaks the hub's [protocol](protocol.md) | `adapters/<framework>/` | 290 to 604 code lines |
| a hospital client: the framework's normal client code around one call to `flhub_core.train` | `clients/<framework>/` | 38 to 75 code lines |
| deployment scripts and a guide | `deploy/central/<framework>/`, `deploy/<framework>-vm/`, `docs/frameworks/<framework>.md` | see the last section |

The orchestrator, the hub core, the aggregators, the protocol and `flhub_core` stay as they are. None of them changed for NVFlare, vantage6 or Flower. If your framework seems to need a change there, the adapter is the place to solve it.

## Before you start

1. Set up the environment and run the tests as in [getting started](getting-started.md).
2. Read the [client contract](client-contract.md) (what a hospital client must do) and skim the [protocol](protocol.md) (what an adapter must answer).
3. Run the skeleton. It contains both adapter patterns on a toy framework and passes every check of this page on one machine in under a minute:

```bash
export FLHUB_DATA_DIR=/tmp/agnosticfl/data
bash examples/new-framework/check.sh
```

Expected: `12 passed, 1 skipped` twice, `"status": "finished"`, and a line ending in `hashes_equal=True ... -> PASS`. The files and what to replace in them are described in [`examples/new-framework/`](../examples/new-framework/README.md).

## Step 1. Choose the adapter pattern

Both patterns are base classes in [`adapters/common/`](../adapters/common/). They implement the protocol for you: parameter checks, error codes, storing models in the hub core, deadlines, cancels and progress per site.

| | `BaseAdapter` (direct) | `RelayAdapter` (relay) |
|---|---|---|
| Use when | a program outside the framework's server can start work at the sites and fetch the results through the framework's API | only code that runs inside the framework's server can reach the sites |
| Existing example | vantage6: the adapter is a vantage6 user that creates one task per site and polls its result | NVFlare: a `ModelController` in a long-running job; Flower: a ServerApp in a long-lived run |
| You write | two methods, `site_status()` and `run_round()` | a small adapter class and the code that starts the relay and starts it again when it ends, plus the relay: a loop inside the framework's server that asks the adapter for work |
| Start from | [`examples/new-framework/adapter.py`](../examples/new-framework/adapter.py) | [`examples/new-framework/relay.py`](../examples/new-framework/relay.py) |
| Smallest real one | [`adapters/mock/service.py`](../adapters/mock/service.py), 100 code lines | [`adapters/flower/service.py`](../adapters/flower/service.py) with [`server_app.py`](../clients/flower/flhub_flower/server_app.py); [`adapters/nvflare/service.py`](../adapters/nvflare/service.py) also restarts the relay when a site must rejoin |

Choose the direct pattern when you can; it has one process less to keep alive.

## Step 2. Write the adapter

Copy the skeleton file to `adapters/<framework>/service.py` and replace the lines marked `REPLACE` with calls to your framework. Read addresses and credentials from options or environment variables, never from the code.

### Direct pattern

The base class is in [`adapters/common/base.py`](../adapters/common/base.py).

```python
class MyAdapter(BaseAdapter):
    adapter_name = "myfw"
    framework = "myfw"
    framework_version = "1.2.3"

    def site_status(self) -> dict[str, str]:
        """{site_id: "online" | "offline" | "unknown"} for every site this adapter serves."""

    def run_round(self, task, weights, client_config) -> list[SiteResult]:
        """Blocking, in a worker thread. Send `weights` and `client_config` (the dispatch train_config
        plus "round") to `task.sites` through the framework; report each site as soon as it is done."""
        ...
        self.report_site(task, SiteResult(site, num_examples, metrics, client_code_version, weights=new))
        self.report_site_error(task, other_site, "<the framework's own error text>")
        return []
```

- `run_round` waits for the sites. While it waits it must check `task.cancelled`, `task.site_cancelled(site)` and `task.deadline_exceeded()`, and stop the framework's work for a cancelled site.
- `on_cancel_sites(task, sites)` is called right after a cancel for single sites; use it when the framework needs an explicit stop call.
- Return `[]` when you reported every site with `report_site`; or return the full list at the end instead of reporting one by one.
- Start the service with `MyAdapter(sites, HubClient(hub_url)).serve(host, port)`.

### Relay pattern

The base class is in [`adapters/common/relay.py`](../adapters/common/relay.py). The adapter class needs little more than its name. The relay runs inside the framework's server:

```python
relay = RelayClient("http://127.0.0.1:<adapter port>", "http://127.0.0.1:<hub core port>")
while True:
    relay.report_sites({site: "online" for site in connected_sites})   # every pass; a report expires after 90 s; "offline" for sites that left
    job = relay.next_job(timeout=30)              # {"type": "train" | "idle" | "shutdown", ...}
    if job["type"] == "shutdown":
        break
    if job["type"] != "train":
        continue
    weights = relay.get_model(job)                # {name: float32 ndarray} from the hub core
    # send weights + job["config"] to job["sites"] through the framework; for each reply:
    relay.post_site_result(job["job_id"], relay.result(site, new_weights, n, metrics, code_version))
    # result() stores the weights in the hub core; the adapter gets a reference
    # or: relay.post_site_error(job["job_id"], site, "<the framework's own error text>")
    # while waiting: relay.job_status(job["job_id"])["sites"]; stop and cancel every site not "running"
```

- Report the sites on every pass of the loop, also while a round runs. The adapter lists a site as online only while a report younger than 90 s says so (`site_status_ttl_s`); without reports every site is `unknown` and no round starts.
- The relay must know which of the framework's clients is which hub site. NVFlare client names are the site ids; Flower node ids are numbers, so its relay asks every node for its site id with a query message. Decide this before you write the loop.
- The relay imports `adapters.common`. Install the hub package in the environment in which the framework's server runs its jobs, or ship it with the job, as the NVFlare adapter does.
- `job["config"]` is the training configuration of the round. Pass it to the hospitals unchanged.
- Give the relay an identity that changes with its code (the Flower adapter uses a hash of the app bundle) and send it with every poll. Tell a relay with another identity to stop, and never hand it a job; otherwise an old relay takes jobs after an update.
- The adapter must also keep the relay alive, because the relay is a job of the framework and can end. The NVFlare adapter submits and restarts its relay job through NVFlare's API; the Flower adapter starts its relay run again with `flwr run`. Plan this part early: it is most of the code of both adapters. `relay_seen_s()` gives the seconds since the relay last polled, and `request_relay_shutdown()` asks it to end. When it is too old, report every site as `unknown` and fail the rounds that relay had taken at once, so that the hub retries them instead of waiting for the deadline (the Flower adapter does this after 20 s, [`adapters/flower/service.py`](../adapters/flower/service.py)).

### What the adapter must do for each protocol feature

| Feature | What the adapter must do | You use |
|---|---|---|
| progress per site, and collecting a round before every site is done | report each site as soon as it is done | `report_site`, `post_site_result` |
| failure of one site | report the failed site with the framework's own error text; the other sites go on | `report_site_error`, `post_site_error` |
| cancel of one site | stop the framework's work for that site promptly, or its next round waits behind the old one | `task.site_cancelled`, `on_cancel_sites`, `job_status` |
| sites that are offline | list them as `offline`; they must not block a round for the others | `site_status()` |
| a choice of dataset per run | only if the framework, not the client, selects the data: map the field `data_variant` to it (vantage6 maps it to a database label) | `task.data_variant`, `job["data_variant"]` |
| large models | nothing; models are streamed through the hub core, and the base class accepts request bodies up to 2048 MiB | |

An adapter that reports all sites together at the end still works. A run then cannot continue with part of the sites (`min_sites`) or use a deadline per round.

## Step 3. Write the hospital client

Write the client in the framework's standard pattern around one call, and return four things:

```python
from flhub_core.train import train

new_weights, num_examples, metrics = train(weights, data, config)   # data: the site's own data
# send back: new_weights, num_examples, metrics and flhub_core.code_version()
```

- [`examples/new-framework/client.py`](../examples/new-framework/client.py) holds this part as `train_round()`, with `load_data()` to open the site's data file; call both from your framework's client code.
- Ship `flhub_core` to the hospitals through the framework's own channel for code (a job, an image, an app bundle), so that a new version needs no step at a hospital.
- At a hospital only three things should be specific to the hub: the connection to the framework's server, its credentials, and the location of the data.
- The rules are in the [client contract](client-contract.md). The three existing clients are in [`clients/`](../clients/), with annotated copies in [`examples/`](../examples/README.md).

## Step 4. Pass the conformance suite

The conformance suite is the admission test for an adapter. [`tests/conformance/`](../tests/conformance/) runs 13 tests against a running adapter with real sites behind it:

| Test | Checks |
|---|---|
| health, discover schema, all sites online | the service answers; `discover` is complete and well-formed |
| error codes | unsupported protocol (`-32010`), unknown method, unknown site (`-32011`), unknown task (`-32012`) |
| round matches direct training | every returned update equals `flhub_core.train` on the same data, to 1e-6 (0.0 in every test of the three adapters) |
| busy, then a second round | a second dispatch for busy sites is `-32015`; later rounds work |
| cancel, then recover | `cancel` works and the next round is correct |
| subset dispatch | a dispatch to one site trains only that site |
| partial collect + site cancel + next dispatch | cancel one running site, collect the others, dispatch the next round at once |
| offline site does not block | a registered but offline site does not block the others |
| adapter restart between rounds | the adapter comes back and serves the next round (`--restart-cmd`) |
| payload-64 echo | 64 MiB per site each way, returned exactly |
| data-variant round | one round on a second dataset and partition (`--variant`) |


```bash
python -m pytest tests/conformance --adapter http://127.0.0.1:<adapter port> --hub http://127.0.0.1:8800 \
    --sites <site> <site> --restart-cmd "<command that restarts the adapter>" \
    --variant organamnist-dir0.3 --report conformance-<framework>.json -v -s
```

Two things to know before you run it:

- The suite trains the same data locally and compares. The sites under test must therefore carry benchmark names (the [benchmark sites](README.md#terms-used-in-these-pages): `nvf-h1` to `flw-h6` and the extra sites `nvf-h7` to `flw-h12`, listed in [`data.py`](../flhub_core/src/flhub_core/data.py) and [`partition.py`](../flhub_core/src/flhub_core/partition.py)) and the data written by `python -m flhub_core.data materialize`. Give two test clients of your framework such names. Do not run the suite on real hospitals.
- `python -m pytest tests/conformance --adapter mock` tests the suite itself, without any framework.

## Step 5. Add deployment scripts and a run configuration

Follow the layout of the existing frameworks ([`deploy/`](../deploy/README.md)), so that the top-level scripts and the status check include the new one.

| What | Files | Rule |
|---|---|---|
| Server side | `deploy/central/<framework>/{install,start,stop,status}.sh` | `status.sh` exits 0 only if the framework's server and the adapter are up and every site is online |
| Test hospitals | `deploy/<framework>-vm/{install,start,stop,status}.sh` and a `README.md` with the five headings of the other folders | |
| Addresses and ports | [`deploy/topology.env`](../deploy/topology.env): the machine's address, a free adapter port (the existing ones are 8811 to 8813), the framework's own ports | no address or port in a script |
| Versions | [`deploy/versions.env`](../deploy/versions.env): the pinned version of the framework | |
| Run configuration | an entry under `adapters:` with a name, the adapter's URL and its sites, as in [`examples/new-framework/run.yaml`](../examples/new-framework/run.yaml); for the experiment configurations, [`configs/stage2/topology.yaml`](../configs/stage2/topology.yaml) | this entry is the only place where the hub learns about the adapter |

## Step 6. Run rounds and compare with the simulation

```bash
python -m flhub_core.selfcheck                      # at a test hospital: must print the same digest as on the hub
python -m hub.orchestrator run --config <your config> --rounds 3 --name <framework>-3r
python -m hub.sim --config <your config> --rounds 3 --compare ~/flhub-runtime/runs/<framework>-3r-latest
```

The last command trains the same rounds without any framework and compares the final models. It must print `hashes_equal=True ... -> PASS` (the output calls this check `INV-1`). If the hashes differ, the hospital trained something else than the hub expects: check the `flhub_core` version at the hospital, the data files, and that the client passes the configuration unchanged.

## Step 7. Write the guide

Copy [`frameworks/_template.md`](frameworks/_template.md) to `docs/frameworks/<framework>.md` and fill its six sections. Add the framework to the tables in the [support matrix](support-matrix.md), to [`deploy/README.md`](../deploy/README.md) and to the [documentation index](README.md).

## Checklist

- [ ] Adapter: a `BaseAdapter` or `RelayAdapter` subclass with `site_status()`, a report per site, errors with the framework's own text, and cancels.
- [ ] Relay, if any: asks the adapter for work, sends the configuration unchanged, posts each site's result as it arrives, obeys cancels, survives a restart of the adapter.
- [ ] Hospital client: the framework's standard pattern, one call to `flhub_core.train`, returns weights, `num_examples`, metrics and `flhub_core.code_version()`.
- [ ] New `flhub_core` versions reach the hospitals through the framework's channel for code, with no step at a hospital.
- [ ] `python -m flhub_core.selfcheck` at a test hospital prints the hub's digest.
- [ ] Conformance suite: 13 of 13 against a test deployment.
- [ ] Three rounds with the orchestrator, then `hub.sim --compare`: `hashes_equal=True`.
- [ ] Unit tests of the adapter with a fake of the framework's API, as in `tests/unit/test_vantage6_adapter.py` (the existing ones are 175 to 275 lines).
- [ ] Deployment scripts with a `status.sh`, entries in `deploy/topology.env` and `deploy/versions.env`, a run configuration.
- [ ] A guide from the template, and the framework added to the support matrix.

## Size of the existing adapters

For planning. Code lines are lines that are neither blank nor comments ([`scripts/docs/loc.py`](../scripts/docs/loc.py), [loc.md](results/evidence/loc.md)). All three adapters build on the shared base in `adapters/common/` (1,182 lines).

| | NVFlare | vantage6 | Flower |
|---|---|---|---|
| Adapter type | `RelayAdapter` | `BaseAdapter` | `RelayAdapter` |
| Adapter code lines | 604 in 5 files: service 239, relay controller 208, FLARE API wrapper 84, job export 72, package 1 | 290: service 288, `__main__` 2 | 553: adapter and relay launcher 210, relay ServerApp 342, package 1 |
| Hospital client | 39 | 38 algorithm + 16 Dockerfile, 11 configuration lines | 75 (ClientApp 50, records 24, package 1), 26 configuration lines |
| Unit tests | 175 lines, 12 tests (fake FLARE API) | 225 lines, 10 tests (fake vantage6 client) | 275 lines, 11 tests (fake `Grid` running the real ClientApp) |
| Testbed deployment, incl. experiment tools | 1,137 | 1,162 (+ 107 configuration) | 940 (+ 27 configuration) |
| Framework concepts used | 6: server workflow (`ModelController`), `FLModel`, Client API, Job API, FLARE API, provisioning | 10: user, organisation, collaboration, node, task, run, result, database label, algorithm image, node policy (14 distinct client calls) | ServerApp and `Grid` messaging, records (`ArrayRecord`, `ConfigRecord`, `MetricRecord`), ClientApp, `flwr run`, SuperLink and SuperNode options |


Moving the NVFlare adapter from protocol `flhub/0.1` to `flhub/0.2` changed it by +313/−94 lines and its hospital client by 0 lines. What each framework costs to run is in [cost and efficiency](cost-and-efficiency.md).
