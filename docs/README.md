# Documentation

AgnosticFL runs one federated-learning server (the hub) across hospitals that use different frameworks: NVFlare, vantage6 and Flower. Start with [Getting started](getting-started.md); the pages below go deeper.

| Page | What it covers |
|---|---|
| [Getting started](getting-started.md) | Run the hub core, a mock adapter, the orchestrator and the simulation on one machine, then connect a real framework. |
| [Architecture](architecture.md) | Components, one round step by step, determinism, partial participation and resume, the trust and security model. |
| [Protocol](protocol.md) | `flhub/0.1` and `flhub/0.2`: the JSON-RPC protocol between the orchestrator and the adapters, and the hub core API. |
| [Client contract](client-contract.md) | What every hospital-side client must receive, run and return, independent of the framework. |
| [Guide: deploy and bring your own algorithm](guide.md) | Deploying on your own machines step by step (addresses, firewall, credentials), training and watching a federation, developing a model, dataset or training method and rolling it out, hospital kits, troubleshooting. |
| [hello-pt on every framework](hello-pt.md) | NVFlare's hello-pt example (CIFAR-10) across NVFlare, vantage6 and Flower hospitals; hospital kits; changing the model or data centrally. |
| [Examples](../examples/README.md) | Per framework a minimal client and an annotated server side to copy, each runnable without a deployment; a skeleton for a new framework. |
| [NVFlare](frameworks/nvflare.md), [vantage6](frameworks/vantage6.md), [Flower](frameworks/flower.md) | Per framework, in the same six sections: summary, how it works, set-up with your own framework server, configuration, limits and known issues, troubleshooting. |
| [Adding a framework](adding-a-framework.md) | A new adapter: `BaseAdapter` or `RelayAdapter`, the conformance suite, a checklist and the measured effort. |
| [Aggregators](aggregators.md) | The six server aggregators, their parameters and tuned values, and how to add one. |
| [Deployment](deployment.md) | The hub and an adapter next to an existing framework server; the reference 4-VM testbed. |
| [Reproducing results](reproducing-results.md) | How `configs/`, `scripts/` and `deploy/` reproduce the first study's and larger-study results. |
| [Support matrix](support-matrix.md) | Frameworks and tested versions, features, measured limits, what is not supported. |
| [Cost and efficiency](cost-and-efficiency.md) | What it cost to build and what it costs to use the framework-agnostic server. |
| [Limitations and future work](limitations-and-future-work.md) | Testbed and method limits, framework findings, prioritised future work. |
| [Design decisions](design/decisions.md) | The architecture decision records (ADR-001 to ADR-022). |
| [Results](results/README.md) | Headline numbers of both studies, their summaries, figures and evidence. |

A new framework guide starts from [frameworks/_template.md](frameworks/_template.md).

## Terms used in these pages

| Term | Meaning |
|---|---|
| hub, central | the operator's machine: hub core, orchestrator, the framework servers and their adapters |
| site, hospital | one participant; the testbed's example sites are `nvf-h1`, `nvf-h2` (NVFlare), `v6-h3`, `v6-h4` (vantage6), `flw-h5`, `flw-h6` (Flower) |
| benchmark site | a site name with public demo data and a pinned sha256: the six testbed sites `nvf-h1` … `flw-h6` and the extra sites `nvf-h7`, `nvf-h8`, `v6-h9`, `v6-h10`, `flw-h11`, `flw-h12`; any other site brings its own data |
| adapter | the server-side piece that connects one framework to the hub |
| envelope | one site's answer for one round: metrics and a reference to its weights |
| equivalence check, `INV-1` | a real run compared round by round with the framework-free simulation; the program prints it as `INV-1 … hashes_equal=True` |
| first study, larger study | the two test campaigns behind the results: first one FedAvg run across the three frameworks, then a study of data, aggregators, model sizes, faults and cost. File names, folders and tags still call them stage 1 and stage 2 (`stage1/`, `stage2/`, `stage2-final`) |
| E1 to E7 | the experiments of the larger study, used in the results pages and file names: E1 data heterogeneity, E2 aggregators, E3 model size, E4a update size, E4b bandwidth, E5 number of sites, E6 robustness, E7 comparison with each framework's own FedAvg |
| relay | the hub's piece that runs inside the NVFlare server (a job) or the Flower SuperLink (a ServerApp) and passes models between the framework and the adapter |
| FAB | Flower App Bundle: the package of a Flower app that the SuperLink sends to the SuperNodes |
| payload, echo model | an update of a chosen size without real training (`payload-<N>` = N MiB), used to measure transport alone |
| fan-out | the time from dispatching a round to the last site's result |
| C1, C2 | the two comparisons with each framework's own FedAvg: C1 a small CNN with training, C2 a 45 MiB update without training |
| RQ1, INV-4 | labels in the generated evidence tables: RQ1 the equivalence results, INV-4 the same real run repeated and compared |
| W&B | Weights & Biases, the experiment tracker the test runs were uploaded to; optional |
| netem | the Linux traffic shaper used to emulate slower links |
| ADR-nnn | a numbered record in [design decisions](design/decisions.md) |
| reference testbed | the four machines the results were measured on; your own addresses go in [`deploy/topology.env`](../deploy/topology.env) |
