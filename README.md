# AgnosticFL

**One federated-learning server for hospitals that use different frameworks.** Hospitals keep their own framework (**NVFlare**, **vantage6** or **Flower**) and run its standard client; one hub trains a single model across all of them with weighted FedAvg or five other server aggregators.

Per framework, a small server-side **adapter** makes the hub a normal participant of that framework and speaks one framework-free protocol (`flhub/0.2`, JSON-RPC) to the hub's orchestrator. It is for operators and researchers who want to federate across framework boundaries, or keep aggregation, participation and checkpoints in one place, without asking hospitals to change their software.

## Architecture

```
 operator's machine (<central-host>)
 ┌─────────────────────────────────────────────────────────────────────────────┐
 │ ORCHESTRATOR  hub/orchestrator   rounds · aggregation · validation · eval   │
 │ HUB CORE      hub/core :8800     blob store (sha256-addressed) · model spec │
 └───────▲─────────────────────▲─────────────────────▲─────────────────────────┘
   flhub/0.2 JSON-RPC: discover · dispatch · tasks/get · collect · cancel
 ┌───────┴────────┐    ┌───────┴────────┐    ┌───────┴────────┐
 │ NVFlare adapter│    │vantage6 adapter│    │ Flower adapter │
 │ :8811 + relay  │    │ :8812 (v6 user)│    │ :8813 + relay  │
 │ ModelController│    │                │    │ ServerApp      │
 ├────────────────┤    ├────────────────┤    ├────────────────┤
 │ NVFlare server │    │ vantage6 server│    │ Flower         │
 │ :8002 (mTLS)   │    │ :7601          │    │ SuperLink :9092│
 └───────▲────────┘    └───────▲────────┘    └───────▲────────┘
 hospitals: NVFlare clients    vantage6 nodes          Flower SuperNodes
            (Client API)       (algorithm image)       (ClientApp)
```

Every hospital trains with the same shared library, `flhub_core` (data loading, models, a deterministic training loop). That makes aggregation across frameworks valid, and it makes training bit-reproducible: the same weights, data and configuration give the same result on every machine and inside the vantage6 image.

One round: the orchestrator stores the global model in the hub core and calls `dispatch` on every adapter in parallel. Each adapter sends the model through its framework's own channel to its hospitals, and each hospital runs `flhub_core.train` in its standard client. The adapter turns each reply into an envelope (weights stored in the hub core). The orchestrator validates every envelope, aggregates (float64, fixed site order), evaluates on its test split and writes a checkpoint. Details: [architecture](docs/architecture.md), [protocol](docs/protocol.md).

## Quick start (one machine, no framework)

The hub core, a mock adapter that trains six example sites, the orchestrator and the framework-free simulation; Linux with [uv](https://docs.astral.sh/uv/):

```bash
git clone https://github.com/Zare2001/AgnosticFL.git
cd AgnosticFL
bash scripts/setup.sh              # .venv with the pinned versions of deploy/versions.env
. .venv/bin/activate
mkdir -p /tmp/agnosticfl
export FLHUB_DATA_DIR=/tmp/agnosticfl/data
python -m hub.core --port 8800 --root /tmp/agnosticfl/hubcore > /tmp/agnosticfl/hubcore.log 2>&1 &
python -m adapters.mock --port 8819 > /tmp/agnosticfl/mock.log 2>&1 &
until curl -sf http://127.0.0.1:8800/health; do sleep 2; done; echo
until curl -sf http://127.0.0.1:8819/health; do sleep 2; done; echo
python -m hub.orchestrator run --config configs/mock-3r.yaml --runs-dir /tmp/agnosticfl/runs
python -m hub.sim --config configs/mock-3r.yaml --runs-dir /tmp/agnosticfl/runs --compare /tmp/agnosticfl/runs/mock-3r-latest
```

The last command prints `INV-1 … hashes_equal=True max_abs_diff=0.000e+00 -> PASS`: the run through the adapter equals the simulation. The step-by-step version with tests and clean-up is [getting started](docs/getting-started.md); to connect a real framework, see its guide: [NVFlare](docs/frameworks/nvflare.md), [vantage6](docs/frameworks/vantage6.md), [Flower](docs/frameworks/flower.md).

## Results in short

Measured on a reference testbed of four virtual machines with two hospitals per framework; timings depend on hardware and network, so expect other values on yours ([the reference testbed](docs/deployment.md#the-reference-testbed)).

Every compared real run equals its framework-free reference bit for bit; 86.5 % accuracy federated across the three frameworks against 86.1 % centralized (PneumoniaMNIST, 30 rounds); no changed line in the hospitals' client code while models, data and aggregators changed on the hub; round-time overhead between −20 % and +10 % against each framework's own FedAvg. Numbers and sources: [results](docs/results/README.md), [cost and efficiency](docs/cost-and-efficiency.md), [support matrix](docs/support-matrix.md).

## Where to go next

| You want to | Read |
|---|---|
| run it on one machine, step by step | [Getting started](docs/getting-started.md) |
| deploy a server and hospitals, bring your own model or data | [Guide](docs/guide.md), [`deploy/`](deploy/README.md) |
| connect one framework | [NVFlare](docs/frameworks/nvflare.md), [vantage6](docs/frameworks/vantage6.md), [Flower](docs/frameworks/flower.md) |
| understand the design | [Architecture](docs/architecture.md), [Protocol](docs/protocol.md), [Client contract](docs/client-contract.md) |
| continue the project | [CONTRIBUTING.md](CONTRIBUTING.md) (set-up, tests, rules, how to check that everything still works), [Limitations and future work](docs/limitations-and-future-work.md) (what is unfinished) |
| add a framework or an aggregator | [Adding a framework](docs/adding-a-framework.md), [Aggregators](docs/aggregators.md), [Examples](examples/README.md) |
| see everything | [docs/README.md](docs/README.md) |

## Repository layout

| Path | What |
|---|---|
| `hub/` | hub core (blob store), orchestrator (rounds, checkpoints), aggregators, framework-free simulation |
| `adapters/` | one server-side adapter per framework, their shared base (`common/`), and a mock adapter |
| `flhub_core/` | the training library that every hospital runs, unchanged across frameworks |
| `clients/` | the hospital-side entry point per framework |
| `deploy/` | install, start, status and stop scripts for the server and the hospital machines |
| `configs/`, `scripts/`, `tests/`, `examples/`, `tools/`, `docs/` | run configurations, tooling, tests, examples to copy, the testbed's message bus, documentation |

## Project status

Research prototype, version 0.3.0 ([changelog](CHANGELOG.md)). Tested with NVFlare 2.9.0, vantage6 4.15.2 and Flower 1.39.0 on Python 3.11.17 with torch 2.14.1 (CPU) on Ubuntu 24.04 ([`deploy/versions.env`](deploy/versions.env)). The hub sees every model update in plaintext and has no secure aggregation or differential privacy; see the [trust and security model](docs/architecture.md#trust-and-security-model) before you use it with real patient data. Contributions: [CONTRIBUTING.md](CONTRIBUTING.md).

## Citation

If you use this software, please cite it with the metadata in [`CITATION.cff`](CITATION.cff) (GitHub shows it under "Cite this repository").

## License

No license has been chosen yet. Until a LICENSE file is added, all rights are reserved by the author.

## Acknowledgements

Developed at [SURF](https://www.surf.nl), the collaborative organisation for IT in Dutch education and research; the test infrastructure ran on SURF Research Cloud. The datasets are from [MedMNIST v2](https://medmnist.com) (CC BY 4.0).

## History

The complete development history, including the planning documents, is kept on branch [`archive/agentic-build`](https://github.com/Zare2001/AgnosticFL/tree/archive/agentic-build) and at the tags [`stage1-final`](https://github.com/Zare2001/AgnosticFL/tree/stage1-final) and [`stage2-final`](https://github.com/Zare2001/AgnosticFL/tree/stage2-final).
