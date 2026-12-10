# vantage6 guide

How the hub trains with hospitals that run vantage6: what the adapter does, what the hospital runs, how to set it up with your own vantage6 server, and the limits. The protocol is in [`protocol.md`](../protocol.md); what every hospital client must do, whatever its framework, is in [`client-contract.md`](../client-contract.md).

## 1. Summary

In vantage6, a *node* is the program a hospital runs. It connects out to the vantage6 *server*, receives *tasks* and runs each one as a Docker container from an *algorithm image*.

The adapter is a small HTTP service next to your vantage6 server. It logs in as an ordinary vantage6 user. For every training round it creates one task per hospital, and each task runs the method `train` of one algorithm image, with the global model inside the task input. The adapter gives each hospital's result to the hub as soon as that hospital's task is done.

| | |
|---|---|
| Tested version | vantage6 4.15.2, server and node from the official images, server with its default SQLite database |
| Hospital software | the standard vantage6 node; nothing of the hub is installed on the hospital machine |
| Hospital code | one algorithm package of 38 code lines, [`clients/vantage6/v6_flhub/__init__.py`](../../clients/vantage6/v6_flhub/__init__.py), around the shared training library `flhub_core` |
| New training code reaches hospitals as | a new tag of the algorithm image; nodes pull it at their next task, with no hospital step and no restart |
| Correctness | the adapter passes the conformance suite, and every returned model equals local training bit for bit |
| Main limit | with the default SQLite database the time per round grows faster than the model size, and very large models are not delivered; see [section 5](#5-limits-and-known-issues) |

Measured on the reference testbed (four virtual machines with 4 vCPU and 31 GiB RAM each, in one data centre; see [the reference testbed](../deployment.md#the-reference-testbed)). On other hardware or networks the values differ; the causes stay the same. All numbers, their sources and the comparison with NVFlare and Flower are in [cost and efficiency](../cost-and-efficiency.md).

| Measure | On the reference testbed |
|---|---|
| Round time against vantage6's own FedAvg | equal with a small CNN; 14 % faster with a 45 MiB model |
| Fixed time per round | about 6.3 s |
| Time per MiB of model | 1.49 s up to 64 MiB, more above |
| Bytes on the network ÷ model size | 5 to 9 |
| Largest model tested that was delivered | 128 MiB, 468 s per round; 256 MiB failed |

The adapter itself is 290 code lines.

## 2. How it works

### Parts

| Part | Code | Where it runs |
|---|---|---|
| vantage6 server | standard image | your central machine; the nodes connect to it |
| Docker registry | any registry the nodes can reach | holds the algorithm image `flhub/v6-train:<tag>` |
| Adapter | [`adapters/vantage6/service.py`](../../adapters/vantage6/service.py) | next to the server, on `127.0.0.1`; serves the hub's JSON-RPC protocol |
| Algorithm image | [`clients/vantage6/`](../../clients/vantage6/) and `flhub_core` | inside each hospital's algorithm container, pulled per task |
| Node | standard vantage6 node image | each hospital, in Docker |

In vantage6 terms, each hospital is one *organisation*, and the hub's site id is the organisation's name. The hub operator has its own organisation with the adapter's user. All of them are members of one unencrypted *collaboration*. The operator's organisation must be a member, because vantage6 lets only members create tasks.

### One round

1. The hub's orchestrator sends `dispatch` to the adapter with a reference to the global model and the training configuration.
2. The adapter reads the model bytes from the hub core and base64-encodes them once. It never parses the weights.
3. For each hospital it creates one vantage6 task for that organisation. The task names the algorithm image and the database to train on.
4. The node pulls the image, starts the algorithm container with that database and calls `train`.
5. `train` runs one local round with `flhub_core` and returns JSON. The node sends it to the server.
6. The adapter polls each task. When one is completed, it downloads the result and checks that it comes from the right site and was trained from this round's model. Then it stores the weights in the hub core and reports the site.
7. A failed task becomes an error for that site only, with the end of the task log. The other sites go on.
8. A cancelled site, or a site that is still busy at the deadline, is stopped with vantage6's task kill.

The adapter uses one task per hospital, not one task for all. In vantage6 4.15.2 a task for several organisations fails as a whole when one of them fails, and the others cannot be stopped one by one. See the [design decisions](../design/decisions.md).

### What the hospital runs

The hospital code is one function. This is all of it, shortened; the full file is [`clients/vantage6/v6_flhub/__init__.py`](../../clients/vantage6/v6_flhub/__init__.py), and a commented copy that runs without a node is in [`examples/vantage6/client/`](../../examples/vantage6/client/).

```python
@metadata                     # vantage6: gives the organisation id of this node
@data(1)                      # vantage6: gives the task's database as a DataFrame
def train(df, meta, weights_b64: str, train_config: dict, sites: dict | None = None) -> dict:
    org_id = int(meta.organization_id)
    site_id = (sites or {}).get(str(org_id))            # the adapter sends the map id -> site name
    raw = base64.b64decode(weights_b64)                 # the global model
    site_data = fdata.load_site(df)                     # flhub_core: the same data loading everywhere
    new_weights, num_examples, metrics = ftrain.train(  # flhub_core: one deterministic local round
        fweights.from_safetensors(raw), site_data, train_config)
    return {"weights_b64": fweights.to_b64(new_weights), "num_examples": int(num_examples),
            "metrics": {k: float(v) for k, v in metrics.items()}, "site_id": site_id,
            "organization_id": org_id, "base_model": fweights.sha256_ref(raw),
            "client_code_version": flhub_core.code_version()}
```

The function does no training of its own. Model, data loading and training loop come from `flhub_core`, the same library the NVFlare and Flower hospitals run. The return value is plain JSON, as vantage6 requires.

The image ([`clients/vantage6/Dockerfile`](../../clients/vantage6/Dockerfile)) uses vantage6's standard entry point, `wrap_algorithm()`, so nodes need no change. It starts from Python 3.11 instead of vantage6's Python 3.10 base image, and it pins torch, numpy and safetensors. That makes training give the same bits at every site: `python -m flhub_core.selfcheck` inside the image prints the same digest as on the hub.

### Checklist: your vantage6 client must

1. be a standard vantage6 algorithm image: `PKG_NAME` names your package, `CMD` runs `wrap_algorithm()`, and the package has a function `train`;
2. take the data with `@data(1)` and the organisation id with `@metadata`;
3. accept the keyword arguments `weights_b64`, `train_config` and `sites`;
4. call `flhub_core.data.load_site(df)` and `flhub_core.train.train(weights, data, train_config)` unchanged, with no training, preprocessing or randomness of its own;
5. return only JSON types: `weights_b64`, `num_examples`, `metrics`, `site_id`, `base_model` and `client_code_version`;
6. use the pinned Python, torch, numpy and safetensors versions of [`deploy/versions.env`](../../deploy/versions.env).

## 3. Set it up with your own vantage6 server

The adapter is a vantage6 user, so an existing vantage6 4.15 server and its nodes need no new software. Below, `<central-host>` is the machine of your vantage6 server and `<registry-host>` the machine of your Docker registry.

1. Create the hub's organisation and user. Make the organisation a member of the collaboration the hub will use, and create a user for the adapter in it. The adapter must be allowed to view collaborations, organisations and nodes, to create, view and delete tasks, to view their runs and results, and to send events in the collaboration (vantage6 checks the task kill against that rule).
2. Use an unencrypted collaboration (`encrypted: false`). Each node's `encryption.enabled` must have the same value.
3. Build the algorithm image from the repository root and push it to your registry:

   ```bash
   . deploy/versions.env
   docker build -f clients/vantage6/Dockerfile \
     --build-arg TORCH_VERSION=$TORCH_VERSION --build-arg NUMPY_VERSION=$NUMPY_VERSION \
     --build-arg SAFETENSORS_VERSION=$SAFETENSORS_VERSION --build-arg VANTAGE6_VERSION=$VANTAGE6_VERSION \
     -t <registry-host>:5050/flhub/v6-train:<tag> .
   docker push <registry-host>:5050/flhub/v6-train:<tag>
   ```

4. At each hospital, allow the image and list the data in the node configuration, then restart the node once:

   ```yaml
   databases:
   - label: default                     # the site's data file
     uri: <data-dir>/<site>.csv
     type: csv
   share_config: false                  # recommended, see section 6
   encryption:
     enabled: false
   policies:
     allowed_algorithms:
     - '^<registry-host>:5050/flhub/v6-train(:[A-Za-z0-9._-]+)?(@sha256:[a-f0-9]{64})?$'
   ```

   Escape the dots of the registry host in the expression. A registry without TLS also needs an `insecure-registries` entry in the hospital's Docker daemon.
5. Start the adapter next to the server, with the user's password in the environment:

   ```bash
   export V6_ADAPTER_PASSWORD=<password>
   python -m adapters.vantage6 --port 8812 --sites <site> <site> \
     --image <registry-host>:5050/flhub/v6-train:<tag>
   ```

6. Check. `discover` must list every site as `online`. Then run a few rounds and look at each site's `client_code_version` in the round records of the run directory. The orchestrator warns when a site runs other `flhub_core` code than the hub.

A new hospital makes its own node API key, a random UUID4, and sends it once to the operator over a channel only the operator can read. The operator registers it; the server stores only a hash. The operator never makes a hospital's key. To replace a key, the hospital makes a new one and the operator registers it again; restart the node afterwards, because a connected node keeps its session.

To offer a second data set at a hospital, add one more database to its node configuration. The label is the data variant's name with every character outside `[A-Za-z0-9_]` replaced by `_`, for example `organamnist_dir0_3` for the variant `organamnist-dir0.3`. A run configuration that names the variant makes the adapter ask for that label.

New training code needs no hospital step: build and push a new tag, set `V6_ALGO_IMAGE` to it and restart the adapter. Each node pulls the tag at its next task.

The admission test for an adapter is the conformance suite. It compares every returned model with local training on the same data, so it needs two test organisations with the project's benchmark data. See [adding a framework](../adding-a-framework.md).

The reference testbed does all of the above with scripts. The central side is in [`deploy/central/README.md`](../../deploy/central/README.md) and the hospital side in [`deploy/vantage6-vm/README.md`](../../deploy/vantage6-vm/README.md). Its site names `v6-h3` and `v6-h4` are examples.

The adapter accepts any organisation name in `--sites`.

The scripts accept any name of lowercase letters, digits and hyphens that is a vantage6 site of `SITES` in [`deploy/topology.env`](../../deploy/topology.env) or of `V6_EXTRA_SITES`. The [benchmark sites](../README.md#terms-used-in-these-pages) get their data from `install.sh`. Any other site brings its own data in `~/flhub-data`: `<variant>-<site>.csv` for each data variant the runs use (for example `cifar10-iid-st-mary-1.csv`), and `<site>.csv` only for runs that name no variant. A single hospital can use a [hospital kit](../../deploy/hospital-kit/README.md) instead.

## 4. Configuration

Settings of the adapter (`python -m adapters.vantage6 --help`):

| Flag | Environment variable | Default | Meaning |
|---|---|---|---|
| `--host` | | `127.0.0.1` | address the adapter listens on |
| `--port` | `ADAPTER_PORT` | `8812` | port the adapter listens on |
| `--sites` | `V6_SITES` | `v6-h3 v6-h4` | site ids, equal to the vantage6 organisation names; the reference deployment's `install.sh` sets every vantage6 site of `SITES` plus `V6_EXTRA_SITES` (testbed: `v6-h3 v6-h4 v6-h9 v6-h10`) |
| `--server-url` | `V6_SERVER_URL` | `http://127.0.0.1` | vantage6 server |
| `--server-port` | `V6_SERVER_PORT` | `7601` | vantage6 server port |
| `--api-path` | `V6_API_PATH` | `/api` | vantage6 API path |
| `--collaboration` | `V6_COLLABORATION` | `flhub` | collaboration name |
| `--username` | `V6_ADAPTER_USER` | `hub-adapter` | vantage6 user of the adapter |
| | `V6_ADAPTER_PASSWORD` | required | that user's password; environment only |
| `--image` | `V6_ALGO_IMAGE` | required | algorithm image the nodes pull |
| `--hub` | `FLHUB_HUB_URL` | `http://127.0.0.1:8800` | hub core |
| | `V6_PURGE_MIN_MB` | `16` | delete a round's tasks when the model has at least this many MiB; `0` means every round |

Network: the hospitals need outgoing access to the vantage6 server port and the registry port only. The adapter and the hub core listen on `127.0.0.1`. The reference scripts read hosts and ports from [`deploy/topology.env`](../../deploy/topology.env) (`FLHUB_CENTRAL_IP`, `V6_SERVER_PORT`, `REGISTRY_PORT`, `ADAPTER_V6_PORT`) and versions from [`deploy/versions.env`](../../deploy/versions.env).

Other settings that matter:

| Setting | Where | Effect |
|---|---|---|
| `deadline_s`, `min_sites` | run configuration of the hub | slow or failed sites are cancelled one by one |
| `share_config: false` | node configuration | the node does not publish its configuration to the server |
| `share_algorithm_logs: false` | node configuration | the node stops sending task log lines, which removes the main cost for large models; not tested, and the operator no longer sees task logs |
| PostgreSQL as server database | vantage6 server | should remove the same cost; not tested |

Credentials:

| Credential | Made by | Kept |
|---|---|---|
| adapter user's password | operator | in the adapter's environment, read from a file with mode 600 |
| node API key | the hospital | at the hospital, in its node configuration (mode 600); the server stores a hash |
| registry login | registry owner | not used on the testbed, where the registry has no login and the firewall limits access |

## 5. Limits and known issues

Limits of vantage6 4.15.2 with its default SQLite server database. They hold on any hardware.

| Limit | Cause | What to do |
|---|---|---|
| The server cannot store a model over about 536 MiB | SQLite rejects a value over 10⁹ bytes, and a stored task input is 1.78 times the model | use a smaller model; PostgreSQL as server database may lift it (not tested) |
| The time per round grows faster than the model size | the server saves the whole task row, input included, for every log line of the algorithm | smaller models, or the untested settings of section 4 |
| A very large model is never delivered | the node loses its result when its connection to the busy server is down at the moment training ends | stay below the size at which your server falls behind |
| Per site and round the network carries about 8.9 times the model down and 1.8 times up | a node downloads each task input five times, and input and result are 1.78 times the model | plan the bandwidth for it |
| Every round has a fixed cost | image check, container start, task and result round trips | none; it matters only for very short rounds |
| The hospital disk grows by about 2.7 times the model per site and round | nodes never delete their task folders | a periodic clean-up, such as [`taskdir_gc.sh`](../../deploy/vantage6-vm/taskdir_gc.sh) |

Measured on the reference testbed (four virtual machines with 4 vCPU and 31 GiB RAM each, in one data centre; see [the reference testbed](../deployment.md#the-reference-testbed)). On other hardware or networks the values differ; the causes stay the same.

| What | Value on the testbed | What it depends on |
|---|---|---|
| Largest model tested that was delivered | 128 MiB, 468 s per round | speed of the server's CPU and disk |
| Model size that failed | 256 MiB: the nodes trained the same round again and again | the same; the cause is the lost result above, so a faster server moves the size, not the failure |
| Time against model size | 128 MiB took 4.1 times as long as 64 MiB | server CPU and disk, number of log lines |
| Bytes on the network ÷ model size | 5 to 5.5 up to 64 MiB; 9 at 128 MiB, where requests were repeated | how often the busy server drops a connection |
| Fixed time per round | about 6.3 s | hospital CPU and disk, image size |
| Server blocked by log lines at 64 MiB | about 60 s per round | server CPU and disk |
| Listing 100 stored tasks of a 1.7-million-parameter model | 12 min | server CPU, disk and memory |

To measure your own values, run the payload-size configurations in [`configs/stage2/e4a/`](../../configs/stage2/e4a/) and record memory with [`deploy/vantage6-vm/experiments/sysmon.sh`](../../deploy/vantage6-vm/experiments/sysmon.sh).

Known issues of vantage6 4.15.2 that the adapter works around or that you must plan for:

- A result is lost when the node's websocket is down at the moment training ends. The server hands the open task back and the node trains again.
- The server saves the whole task row, input included, for every log line of the algorithm. With large models this blocks the server.
- Listing tasks loads every stored input and result, which can take minutes. The adapter asks for tasks by id and deletes large tasks after each round.
- Deleting a task that has subtasks leaves the subtasks' data in the database. On the reference testbed the database file stayed at 1.6 GiB after vantage6's own FedAvg runs.
- The server's large result store cannot be used: uploads fail, and with SQLite the server hangs.
- Only unencrypted collaborations are supported, so the server stores models in plaintext.
- On the testbed the vantage6 API and the registry use plain HTTP behind a firewall. Use HTTPS and a registry with a login for real data.

What would lift these limits, and what should be reported to the vantage6 project, is in [limitations and future work](../limitations-and-future-work.md).

## 6. Troubleshooting

| What you see | Cause | What to do |
|---|---|---|
| `v6 server import` reports success, but logins fail and the server logs "No root user found!" | on Python 3.11 the 4.15 command line writes the import into a throw-away database | run the server image's own `vserver-local import` with `VANTAGE6_DB_URI` set, as `deploy/central/vantage6/install.sh` does |
| `v6 server stop` answers "is not running!" | the same bug gives the container another name | stop the server container with Docker |
| A fresh server has the user `root` with password `root` | the server creates it when no user `root` exists | import `root` with a generated password |
| `v6 node stop` exits with "Can't write to log dir" | the containers write the log directory as root | stop a node with `docker stop vantage6-<site>-user` |
| The server is busy for minutes after a node connects | the node publishes every CSV column name, and the server deletes them one by one | `share_config: false` in the node configuration |
| `v6 node start` exits with "Database label … contains invalid characters" | labels must be Python identifiers | replace other characters by `_`, and do not start with a digit |
| A task fails because a database is missing | the task names a label the node does not have | add that database to the node configuration and restart the node |
| Tasks end as `not allowed` or `non-existing Docker image` | the image does not match `allowed_algorithms`, or the node cannot pull it | correct the expression, or add the registry to Docker's `insecure-registries` |
| Rounds take minutes with a large model, the server is at 100 % CPU, nodes log "Connection error... Retrying" | the log-line rewrites of section 5 | expected; the rounds complete. Use a smaller model or the untested settings of section 4 |
| A node logs `IncompleteRead` after a status update | the busy server cut the response; the update arrived | nothing |
| With a very large model the nodes train the same round again and again and log "Speaking thread had an exception" | the lost result of section 5 | use a smaller model; on the reference testbed 128 MiB worked and 256 MiB did not |
| A task stays `active` and the node logs `FileNotFoundError .../output` | a clean-up deleted a fresh task folder | age folders by their newest file and skip running tasks, as `taskdir_gc.sh` does |
| The hospital disk fills up | nodes never delete task folders | a periodic clean-up, such as `taskdir_gc.sh` |
| Listing tasks takes minutes and the server needs gigabytes of memory | the listing loads all stored data | delete tasks by id; between runs `deploy/central/vantage6/purge.sh --vacuum` |
