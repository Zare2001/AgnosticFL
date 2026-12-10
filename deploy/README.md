# deploy

Install, start, stop and status scripts of the reference testbed: one central machine (hub core, orchestrator, the three framework servers and their adapters) and one hospital machine per framework with two simulated hospitals each. How to deploy the hub next to a framework server you already run is in [deployment](../docs/deployment.md); the per-framework details are in the guides ([NVFlare](../docs/frameworks/nvflare.md), [vantage6](../docs/frameworks/vantage6.md), [Flower](../docs/frameworks/flower.md)).

| Path | What |
|---|---|
| `versions.env` | pinned versions for every machine and image (Python, torch, numpy, frameworks) |
| `topology.env` | the addresses, ports and hospitals of your deployment; it ships with the reference testbed's values, replace them with yours |
| [`central/`](central/README.md) | the central machine: hub core, registry, and per framework the server and its adapter (`central/nvflare/`, `central/vantage6/`, `central/flower/`); hospital kits (`hospital_kits.sh`), shipping a new `flhub_core` (`rollout.sh`), your own models and datasets (`plugins.sh`) |
| [`hospital-kit/`](hospital-kit/README.md) | the scripts inside a kit: install, start, status and stop of the framework's standard client at one hospital |
| [`nvflare-vm/`](nvflare-vm/README.md), [`vantage6-vm/`](vantage6-vm/README.md), [`flower-vm/`](flower-vm/README.md) | the hospital machines of the testbed: `install.sh`, the credential step (`request.sh`, `make_key.sh`, `keygen.sh`), `start.sh`, `status.sh`, `stop.sh` |
| `<fw>-vm/experiments/` | not needed to run a federation: the extra sites of the 12-site test (`extra.sh`), fault injection, CPU throttling, link shaping, monitoring, end-state checks, single-machine development setups |

Every folder has a README with the same five sections (prerequisites, install, start, status, stop), and every script prints what it does, its arguments and its environment variables with `--help`.

**Order of a full deployment:**

1. Central machine: install and start, as in [`central/README.md`](central/README.md).
2. Each hospital machine: `install.sh` and the credential step, in the order of its README. Every hospital makes its own credential (NVFlare certificate request, vantage6 node key, Flower SuperNode key) and sends only what central needs.
3. Central approves or registers it (`central/nvflare/approve.sh`, `central/vantage6/register_node.sh`, `central/flower/register_node.sh`) and returns the public answer. On the testbed these files travel over the message bus in [`tools/`](../tools/README.md).
4. Each hospital machine: `start.sh`, then `status.sh`.
5. Check: `bash deploy/central/status.sh` on the central machine prints `HEALTHY`. The message bus counts in that check; without the bus it prints `UNHEALTHY`, and the lines of the other services tell whether they are up ([guide, section 3.4](../docs/guide.md#34-central)).

The scripts assume Ubuntu (tested on 22.04 and 24.04), `uv`, Docker (central and vantage6 machines), the paths in `topology.env` and run-time state under `~/flhub-runtime/` (never inside the repository). Credentials live in the run-time directories and in `~/.flhub/secrets.env`, never in git.
