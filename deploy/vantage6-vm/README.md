# deploy/vantage6-vm

The vantage6 hospital machine of the reference testbed: two simulated hospitals, `v6-h3` and `v6-h4`, each a standard vantage6 node in Docker. Nothing of the hub is installed here; the training code reaches a node as the algorithm image it pulls for each task. Background: [the vantage6 guide](../../docs/frameworks/vantage6.md). A single real hospital uses a [hospital kit](../../docs/guide.md) instead of these scripts.

Every script prints its description and options with `--help`, and can be run again safely.

## First time

You need Ubuntu 24.04, [uv](https://docs.astral.sh/uv/), Docker (usable by your user), and outgoing access to the vantage6 server port and the registry port of the central machine ([`topology.env`](../topology.env)).

| Step | Where | Command | Result |
|---|---|---|---|
| 1 | here, per site | `bash deploy/vantage6-vm/make_key.sh v6-h3` (then `v6-h4`) | the hospital makes its own node API key, sends it encrypted to central and prints `fp=<fingerprint>` |
| 2 | central, per site | `tools/bus get <id> -o <file> && bash deploy/central/vantage6/register_node.sh <site> <file> --fingerprint <fp>` | central registers the key |
| 3 | here, per site | `bash deploy/vantage6-vm/make_key.sh <site> --confirm <fp>` | the key is marked as registered; only a confirmed key is used |
| 4 | here | `bash deploy/vantage6-vm/install.sh` | node CLI, node image, demo data, node configurations, watchdog |
| 5 | here | `bash deploy/vantage6-vm/start.sh` | both nodes started and connected |
| 6 | here | `bash deploy/vantage6-vm/status.sh` | one line per node; exit code 0 means both are connected |

You can run step 4 before the keys are registered: it prepares everything else and then lists the key steps that are still open.

## Every day

| Task | Command |
|---|---|
| Are the nodes healthy? | `bash deploy/vantage6-vm/status.sh` |
| Start the nodes (running nodes are left alone) | `bash deploy/vantage6-vm/start.sh` |
| Stop the nodes and keep them down | `bash deploy/vantage6-vm/stop.sh` |
| Offer new data files of a site | put `<variant>-<site>.csv` into `~/flhub-data/`, then `install.sh`, `stop.sh`, `start.sh` |
| Replace a node key | `make_key.sh <site> --rotate`, steps 2 and 3 above, then `install.sh`, `stop.sh`, `start.sh` |
| Read a node's log | `bash deploy/vantage6-vm/logs.sh <site>` (add `-f` to follow; `logs.sh watchdog` for the watchdog) |

A watchdog (a cron entry of `install.sh`) runs `start.sh` every minute while the nodes are enabled, so a node that exits comes back by itself. `stop.sh` disables it; `start.sh` enables it again.

## Scripts

| Script | What |
|---|---|
| `make_key.sh` | make, send, rotate and confirm a site's node API key |
| `install.sh` | install the node CLI and image, write the demo data and the node configurations, add the watchdog and the task-folder clean-up; `--island` points the nodes at a server on this machine |
| `start.sh`, `stop.sh`, `status.sh`, `logs.sh` | run the two nodes and read their logs |
| `taskdir_gc.sh` | delete finished task folders, which vantage6 4.15.2 nodes never delete (run every minute by cron) |
| `common.sh`, `node.template.yaml` | shared settings and helpers; the node configuration template |
| `extra.sh` | the two extra hospitals `v6-h9` and `v6-h10` of the 12-site test: `install`, `start`, `stop`, `status` |
| `keytest.sh` | test of hospital-made keys in a separate collaboration, next to the live nodes |
| `island.sh`, `island_round.py` | a complete development setup on this machine (hub core, registry, server, adapter, two nodes) |
| `inject.sh`, `straggler.sh`, `netem.sh` | experiment tools: fault injection, CPU throttling of one site, link shaping |
| `sysmon.sh`, `run_follow.py` | monitoring during runs, and the summaries sent to central |
| `endstate.sh` | checks that no experiment tool is still active; changes nothing |

## Where things are

| Path | What |
|---|---|
| `~/flhub-runtime/vantage6/keys/` | the node API keys (mode 600), never in git |
| `~/flhub-runtime/vantage6/` | watchdog marker `nodes.enabled`, `watchdog.log`, `taskdir_gc.log`, experiment state |
| `~/.config/vantage6/node/<site>.yaml` | the node configurations (mode 600, they hold the key) |
| `~/flhub-data/` | the sites' data files, one CSV per data variant |
| `~/venvs/v6/` | the vantage6 node CLI |

## When something fails

| Message | Do |
|---|---|
| `uv is not installed`, `docker is not installed`, `this user cannot use Docker` | follow the hint in the message, then run the script again |
| `no node API key for <site>` | steps 1 to 3 above |
| `<key> is not confirmed as registered` | step 3 above, with the fingerprint central reported |
| `not installed yet` or `no node config for <site>` | `bash deploy/vantage6-vm/install.sh` |
| `node <site> not connected` | read the log lines the script prints (more: `logs.sh <site>`); check the server address and port, the firewall, and that central registered this key |
| `status.sh` shows `DOWN` | `bash deploy/vantage6-vm/start.sh` |

More cases: [troubleshooting in the vantage6 guide](../../docs/frameworks/vantage6.md#7-troubleshooting) and [in the guide](../../docs/guide.md).
