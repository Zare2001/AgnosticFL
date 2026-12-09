# Getting started

This page runs the whole hub on one machine, without any federated-learning framework: the hub core, the **mock adapter** (it trains six example sites in-process with the same `flhub_core` code that hospitals run), the orchestrator, the framework-free simulation and the test suites. It takes about five minutes. Afterwards, [connect a real framework](#next-a-real-framework).

## Requirements

- Linux on x86_64 with `git`, `curl` and [uv](https://docs.astral.sh/uv/). The project was tested on Ubuntu 24.04 (AMD EPYC-Rome, AVX2); other platforms are untested.
- About 0.9 GB of disk for the virtual environment (mostly torch) and 20 MB for data.
- Internet access to PyPI, `download.pytorch.org` (CPU wheels of torch) and `zenodo.org` (the 4 MB PneumoniaMNIST file, downloaded and checked against a pinned sha256 on first use).
- For the step-by-step version: ports 8800 (hub core) and 8819 (mock adapter) free on 127.0.0.1; `configs/mock-3r.yaml` uses them. `flhub demo` picks free ports by itself.

## Install

```bash
git clone https://github.com/Zare2001/AgnosticFL.git
cd AgnosticFL
bash scripts/setup.sh
. .venv/bin/activate
```

[`scripts/setup.sh`](../scripts/setup.sh) creates `.venv` with the versions used in all tests, read from [`deploy/versions.env`](../deploy/versions.env): Python 3.11.17, CPU torch, numpy, safetensors, PyYAML, and pytest; `--dev` adds pandas. `make setup` does the same. It installs two packages from this repository: `flhub_core` (the training library) and the hub (`hub`, `adapters`), which brings the `flhub` command. `flhub` without arguments lists its commands; each is a short form of a `python -m` command, and both forms keep working:

| Command | Same as |
|---|---|
| `flhub demo` | everything on this page up to the tests, in one command |
| `flhub run --config C` | `python -m hub.orchestrator run --config C` |
| `flhub sim --config C` | `python -m hub.sim --config C` |
| `flhub core`, `flhub mock` | `python -m hub.core`, `python -m adapters.mock` |
| `flhub selfcheck` | `python -m flhub_core.selfcheck` |

Check that training is deterministic on this machine:

```bash
flhub selfcheck
```

It trains each model of the model zoo for one step on synthetic data and prints one hash per model and a final `digest` line. On the reference hardware the digest is `sha256:ac074a0b79a2d3c6782765480164c0465ac598359dfe91695e893e208f4e5034`. Every machine that takes part in one federation must print the same digest; see [Determinism](architecture.md#determinism-and-flhub_core) if yours differs.

## The short way: one command

```bash
flhub demo
```

It starts a hub core and a mock adapter, runs three rounds of FedAvg through the adapter, repeats the run in the framework-free simulation, compares the weights of every round and stops the services. Data, logs and run directories go to `/tmp/agnosticfl` (`--dir` changes it, `--clean` deletes it afterwards, `--rounds N` trains longer). The last lines are:

```
INV-1 full sim vs /tmp/agnosticfl/runs/mock-3r-latest: hashes_equal=True max_abs_diff=0.000e+00 -> PASS
...
Done. `hashes_equal=True` above means the run through the adapter equals the simulation.
```

The next three sections do the same step by step and explain each part; skip to [Run the tests](#run-the-tests) if the demo is enough.

## Start the hub core and a mock adapter

Run the commands of these three sections in one shell session: later steps use the exported variable and the background jobs of earlier ones.

```bash
mkdir -p /tmp/agnosticfl
export FLHUB_DATA_DIR=/tmp/agnosticfl/data
flhub core --port 8800 --root /tmp/agnosticfl/hubcore > /tmp/agnosticfl/hubcore.log 2>&1 &
flhub mock --port 8819 > /tmp/agnosticfl/mock.log 2>&1 &
until curl -sf http://127.0.0.1:8800/health; do sleep 2; done; echo
until curl -sf http://127.0.0.1:8819/health; do sleep 2; done; echo
```

- The **hub core** stores model weights as blobs, addressed by their sha256, and the model's tensor spec.
- The **mock adapter** speaks the same protocol as the NVFlare, vantage6 and Flower adapters, but trains its sites itself. On its first start it downloads the dataset and writes one CSV file per site into `$FLHUB_DATA_DIR`, which can take a minute.

Each health check prints one JSON line with `"ok": true` once the service answers.

## Run a federated job

```bash
flhub run --config configs/mock-3r.yaml --runs-dir /tmp/agnosticfl/runs
```

The orchestrator discovers the six sites of the adapter and runs three rounds of weighted FedAvg. Each round stores the global model, dispatches it, collects and validates one envelope per site, aggregates, evaluates on the central test split and writes a checkpoint. At the end it prints a JSON summary with `"status": "finished"`. After three rounds the test accuracy is still 0.625, the share of the majority class; the full 30-round configuration reaches 0.865 ([stage-1 results](results/stage1.md)).

The run directory is `/tmp/agnosticfl/runs/mock-3r-<UTC time>`, with the symlink `mock-3r-latest`:

| File | Content |
|---|---|
| `config.json` | the resolved run configuration and the environment |
| `metrics.jsonl` | one line per round: test metrics, round time, per-site metrics |
| `events.jsonl` | retries, failures, dropped sites, resumes; written only when one of them happens |
| `rounds/rNNNN.safetensors`, `rNNNN.state.safetensors`, `rNNNN.json` | global weights, aggregator state and the round record (with the sha256 of both) after round N |
| `summary.json` | final metrics and the hash of the final model |

## Run the framework-free simulation and check equivalence

```bash
flhub sim --config configs/mock-3r.yaml --runs-dir /tmp/agnosticfl/runs --compare /tmp/agnosticfl/runs/mock-3r-latest
```

`flhub sim` (`hub.sim`) runs the same configuration in one process: the same `flhub_core.train`, the same aggregator, the same participants. With `--compare` it checks the real run against the simulation round by round (the equivalence check, INV-1) and prints:

```
INV-1 full sim vs /tmp/agnosticfl/runs/mock-3r-latest: hashes_equal=True max_abs_diff=0.000e+00 -> PASS
```

`hashes_equal=True` means that the global weights after every round are byte-identical. All 69 real runs of stage 2 passed this check, as did the stage-1 30-round run across NVFlare, vantage6 and Flower ([results](results/README.md)).

## Run the tests

```bash
python -m pytest                                    # or: make test
python -m pytest tests/conformance --adapter mock   # or: make conformance
```

- The first command runs the unit tests: `91 passed, 17 skipped`. The skipped tests are the conformance suite (13; it needs `--adapter`), two framework test modules that need the NVFlare or Flower packages (`tests/unit/test_nvflare_adapter.py`, `tests/flower/test_flower_relay.py`), and one `flhub_core` test that needs pandas (a site given as a pandas DataFrame, as vantage6 passes it). With pandas installed (`bash scripts/setup.sh --dev`): `93 passed, 15 skipped`. `make check` runs everything that continuous integration runs.
- The second runs the **adapter conformance suite** against an in-process hub core and mock adapter on free ports: `12 passed, 1 skipped`. The skipped data-variant test also needs `--variant organamnist-dir0.3`, which downloads the 38 MB OrganAMNIST file. A new adapter must pass the same suite; see [Adding a framework](adding-a-framework.md).

## Stop and clean up

```bash
kill %1 %2
rm -rf /tmp/agnosticfl
```

## Next: a real framework

- **Use an existing federation.** Pick the guide for your framework: [NVFlare](frameworks/nvflare.md), [vantage6](frameworks/vantage6.md) or [Flower](frameworks/flower.md). Each guide covers the server-side adapter, the code a hospital runs, and deployment next to an existing framework server; [Deployment](deployment.md) covers the shared parts.
- **Understand the system.** [Architecture](architecture.md) explains one round step by step, [Protocol](protocol.md) is the contract between the orchestrator and the adapters, and [Client contract](client-contract.md) is what every hospital-side client must do.
- **Configure runs.** Stage-1 configurations (`configs/final.yaml`, `configs/mock-3r.yaml`) list their adapters inline. Stage-2 configurations (`configs/stage2/`) add data partitions, models, aggregators and participation policies, and map sites to adapters through `configs/stage2/topology.yaml`; see [Reproducing results](reproducing-results.md) and [Aggregators](aggregators.md).
- **Add a framework.** See [Adding a framework](adding-a-framework.md).
