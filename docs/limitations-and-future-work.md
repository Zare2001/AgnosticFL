# Limitations and future work

What the test results do and do not show, what is known to be wrong or incomplete, and what would come next.

## Testbed limits

- Hardware. Four VMs with 4 vCPUs (AMD EPYC-Rome), 31 GiB RAM and 19 GB disk, CPU-only. The disk stopped the payload sweep: 1024 MiB updates for one framework and 256 MiB for the three-framework federation did not fit ([stage 2](results/stage2.md#e4a-payload-sweep)). CPU-only training limited ResNet-18 to 20 rounds, too few to converge (42.7 % with FedAvg).
- Network. All machines in one data centre (about 0.7 ms round-trip time). Wide-area links exist only as `netem` emulation of rate and delay, without loss, jitter or competing traffic.
- Simulated hospitals. Two hospitals per framework share one VM, so co-located sites compete for CPU, memory, disk and the link; round times include that contention. No real hospital network, firewall or data took part.
- One operator machine. The hub and all three framework servers ran on one VM. Its loss would stop every federation; the tests covered restarts, not the loss of the machine.

## Method limits

- One seed on the real system. Every real run used seed 2026; seeds 2027 and 2028 of the learning experiments ran in the simulation, which is valid only because each real run is hash-identical to its simulation.
- Tuning. Server learning rates were tuned once, on one label-skewed partition, the small CNN and full participation, with one seed; four optima sit on the edge of the grid. The tuned FedAvgM step diverged with a larger model and with partial participation ([aggregators](aggregators.md#divergence-findings)).
- One dataset family. MedMNIST at 28 × 28 pixels (PneumoniaMNIST, OrganAMNIST); the 64-pixel variant was not run.
- Uniform hardware. Bit-exact equality between hospitals, hub and simulation depends on identical CPUs and pinned versions; on mixed hardware the equivalence check needs its tolerance (1e-5).
- Timing granularity. Per-site times come from polling (0.25 s in the orchestrator, about 1 s or more in the frameworks), so sub-second differences are not resolved.

## Framework findings that need upstream work

Each finding is described with its cause in the framework guide's section "Limits and known issues". Drafts of upstream reports (not filed) are [at the end of this page](#draft-upstream-reports).

**NVFlare 2.9.0** ([guide](frameworks/nvflare.md#5-limits-and-known-issues)):

1. One client's job-process failure fails the whole job for all clients (no setting).
2. No per-task abort towards a client: a cancelled task keeps training at the hospital.
3. A restarted client cannot rejoin a running job; the adapter restarts its relay job between rounds.
4. After an abrupt server stop, jobs that were running stay `RUNNING` in the job store.
5. A job's `custom/` folder is appended to `sys.path`, so an installed package shadows the job's copy.

**vantage6 4.15.2** ([guide](frameworks/vantage6.md#5-limits-and-known-issues)):

1. A node drops a finished result when its websocket is down, and trains again after reconnecting.
2. A node receives each run's full input five times per site and round (the run listing, the responses to its three PATCH requests for start time, status and result, and an extra `GET run/<id>`), and that input is base64-encoded twice, so the network carries 5–9× the payload.
3. The server rewrites the whole run row (including its input) for every algorithm log line; with SQLite this blocks the single worker for minutes with large models.
4. Task listings load every stored input and result; deleting a task with subtasks orphans their runs.
5. Nodes never delete their task folders.
6. The large-result store is not usable (1 MiB upload chunks against uWSGI's 1 MiB limit).
7. The command-line tool has formatting bugs on Python 3.11 (worked around, ADR-005 in [design/decisions.md](design/decisions.md)).

**Flower 1.39.0** ([guide](frameworks/flower.md#5-limits-and-known-issues)):

1. A running ServerApp ends with the SuperLink, and Flower does not restart the run.
2. The SuperLink's SQLite database keeps its peak size until it is vacuumed.
3. A SuperNode exits when a SuperLink without a database forgets its id; offline detection is heartbeat-based (up to 60 s).
4. `Grid.send_and_receive` sleeps a fixed 3 s between pulls, so rounds of a built-in strategy come in steps of about 3 s; a configurable interval would help.
5. Flower's FedAvg accumulates in float32 in reply order; with unequal site sizes the result differs from a float64 reference (3e-8 after one round, growing through training). Float64 in a fixed order would make it reproducible.
6. A ClientApp that finishes after its message's time to live logs `NoObjectInStoreError`; a message that names the expired message would show the cause.
7. Every message starts a fresh `flwr-clientapp` process (about 3 s per message); a process that serves all messages of a run would remove most of the fixed cost per round.

Not tested with Flower: certificate renewal without a SuperLink restart, signed FABs (`--trusted-entities`), the adapter on another host than the SuperLink, and versions other than 1.39.0. The SuperLink's local HTTP API has no account authentication.

## Known inconsistencies

| Item | Status |
|---|---|
| The NVFlare and vantage6 deploy scripts accept only the testbed's site-name patterns (`nvf-h<N>`, `v6-h<N>`); the Flower scripts accept any name | other names go through the manual steps in section 3 of each framework guide; widening the check is a code change that needs its own tests |
| [`clients/flower/pyproject.toml`](../clients/flower/pyproject.toml) declares `license = "Apache-2.0"` as Flower app metadata, while no license has been chosen for this repository ([README](../README.md#license)) | kept as is until the author chooses a license |
| [`scripts/equivalence_check.py`](../scripts/equivalence_check.py) stops on run directories written by the current orchestrator: its file pattern also matches the aggregator-state files `rNNNN.state.safetensors` | use `python -m hub.sim --compare <run dir>`, which compares the recorded hashes; fixing the script is a code change |
| The vantage6 adapter supports only unencrypted collaborations (it calls `setup_encryption(None)`) | needs an adapter change |
| The figure `e4a_peak_rss_vs_payload.png` labels its axis MB; the stage-2 report at its tag writes GB for values in MiB / 1000 | the documentation uses MiB and GiB; the values are MiB |
| The generated E3 resource table ([tables.md](results/evidence/stage2/tables.md)) lists vantage6's "largest process" as one container; it is the sum of both sites' training containers (2.1 GiB) | stated correctly in the documentation |
| [cost_model.md](results/evidence/stage2/cost_model.md) derives vantage6's E4b volume V = 17.8 from four input copies; the vantage6 4.15.2 node downloads five (the stage-2 analysis missed the response to the start-time PATCH), so 17.8·P is its downstream volume alone and both directions are 21.36·P | the documentation uses the five copies ([vantage6 guide](frameworks/vantage6.md)); the generated evidence is kept as produced |

## Future work

In order of priority:

1. Privacy and security. Secure aggregation between the adapters, so that the hub sees only the aggregate (a protocol extension with masked updates and an aggregation step), and differential privacy at the clients through `flhub_core`. TLS on every link: HTTPS for vantage6, an authenticated registry and images pinned by digest; the NVFlare admin port on loopback; authentication for the hub's own services; separate operators per framework.
2. vantage6 at larger models. A PostgreSQL server database or `share_algorithm_logs: false` at the nodes (both candidates are untested), support for encrypted collaborations in the adapter, and a test with vantage6 5.x. Further: a blob store for inputs and results once uploads fit the server's limit; an HTTPS proxy, a registry with TLS and login, and the image pinned by digest; task-folder clean-up inside the node.
3. Framework isolation and latency. One NVFlare relay job per hospital, so that one hospital's failure no longer touches the others; a lower NVFlare `task_request_interval` for small models; a Flower relay that survives a SuperLink restart and a SuperLink database that releases space; for Flower, ClientApp processes that serve more than one message (a Flower change: in 1.39.0 every message starts a fresh `flwr-clientapp`, in both isolation modes, which is most of Flower's 5.5 s floor).
4. Methods. More seeds on the real system; a wider tuning grid, with server learning rates per model size and participation level; longer runs of larger models; federated evaluation at the sites; robust aggregators; client control variates (SCAFFOLD).
5. Infrastructure. Heterogeneous hardware with the tolerance mode, real wide-area links, the hub on a separate host from the framework servers, and a pilot with real hospitals, data-quality checks and a governance model for the hub operator.
6. More frameworks through the same adapter contract ([adding a framework](adding-a-framework.md)).
7. Packaging. Published packages for `flhub_core` and the hub, and a license.

## Draft upstream reports

Not filed. They describe the findings above in the form the framework projects ask for.

### NVFlare

> **One client's job-process failure fails the whole job for all clients (NVFlare 2.9.0)**
>
> When the job process of one client dies (killed, or crashed), the server fails the whole job at once: `private/fed/server/fed_server.py:942-951` logs "Failing job ... due to reported failure from <client>: exception" and calls `job_runner.fail_run()`. Every other client loses its in-flight task. An unhandled exception in a Client API script also ends the job.
> Reproduce: a job with two clients running a Client API script with `ScriptRunner` (in-process); while both train, `kill -9` the job process of one client. Expected: the controller sees a failed task for that client and decides what to do, as with `ignore_result_error`. Actual: the job fails for both clients 0.1 s after the kill.
> Proposal: a job-level option that reports a client's job-process failure to the controller as a failed task of that client, instead of failing the job.

> **No way to abort a task at the client (NVFlare 2.9.0)**
>
> `Controller.cancel_task()` ends a task on the server, but the client is not told: a Client API script keeps training and sends a result that the server drops. The client's next task waits until that training ends.
> Reproduce: send a long task to one client with `send()`, cancel it after 1 s with `cancel_task()`; the client log shows the training running to its end.
> Proposal: propagate the cancel to the client, so that `flare.is_running()` (or an abort signal in the Client API) ends the current task.

What would lift the NVFlare limits:

- One relay job per hospital isolates sites: a crash or restart at one hospital no longer touches the others, at the cost of one server job process per site.
- Rejoining a running job would remove the adapter's job restart between rounds. This needs NVFlare support.
- A lower `task_request_interval` helps where latency matters and models are small.
- `ScriptRunner(..., launch_external_process=True)` would make the job's `flhub_core` win over an installed copy, so a rollout would need no hospital step. It was not used because it adds a pipe hop to every model transfer ([design decisions](design/decisions.md), ADR-018).
- Hardening: bind the admin port to loopback (`admin_host` in `fed_server.json`), give the custom-code permission only to a dedicated submitter role, and ship the hospital code as a signed package instead of job custom code.
