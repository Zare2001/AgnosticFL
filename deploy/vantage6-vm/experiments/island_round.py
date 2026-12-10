"""Development helper (island only): dispatch hub rounds to an adapter and report each task's
outcome and timing, e.g. to exercise deploy/vantage6-vm/experiments/inject.sh and straggler.sh.

    ~/venvs/island/bin/python deploy/vantage6-vm/experiments/island_round.py --rounds 3 4 [--sites v6-h3 v6-h4]
        [--model payload-64] [--variant organamnist-dir0.3] [--adapter http://127.0.0.1:8812] [--deadline 600]
"""

from __future__ import annotations

import argparse
import time
from datetime import datetime, timezone

from adapters.common import AdapterClient, HubClient
from flhub_core.model import init_weights
from flhub_core.weights import spec

TRAIN_CONFIG = {"local_epochs": 1, "batch_size": 64, "lr": 0.05, "momentum": 0.0, "seed": 2026}


def utc() -> str:
    return datetime.now(timezone.utc).strftime("%H:%M:%S.%f")[:-3] + "Z"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--rounds", type=int, nargs="+", required=True)
    ap.add_argument("--sites", nargs="+", default=["v6-h3", "v6-h4"])
    ap.add_argument("--adapter", default="http://127.0.0.1:8812")
    ap.add_argument("--deadline", type=float, default=600)
    ap.add_argument("--model", default=None, help="flhub_core model id (default: the stage-1 model)")
    ap.add_argument("--variant", default=None, help="data variant <dataset>-<pid>")
    args = ap.parse_args()
    client, hub = AdapterClient(args.adapter), HubClient()
    cfg = dict(TRAIN_CONFIG)
    if args.model:
        cfg["model"] = args.model
    if args.variant:
        cfg["data_variant"] = args.variant
    w = init_weights(2026, model=args.model) if args.model else init_weights(2026)
    hub.put_spec(spec(w))
    ref = hub.put_weights(w)
    for rnd in args.rounds:
        t0 = time.monotonic()
        extra = {"data_variant": args.variant} if args.variant else {}
        task_id = client.call("dispatch", round=rnd, model={"ref": ref}, train_config=cfg, sites=args.sites,
                              deadline_s=args.deadline, **extra)["task_id"]
        print(f"{utc()} round {rnd}: dispatched {task_id}", flush=True)
        last = None
        while True:
            st = client.get_task(task_id)
            view = (st["state"], st["progress"]["done"], str(st.get("sites")))
            if view != last:
                print(f"{utc()}   {st['state']} {st['progress']} sites={st.get('sites')} error={st.get('error')}",
                      flush=True)
                last = view
            if st["state"] in ("completed", "failed", "cancelled"):
                break
            time.sleep(0.5)
        if st["state"] == "completed":
            envs = client.collect(task_id)
            print(f"{utc()}   collected {[(e['site_id'], e['num_examples']) for e in envs]}", flush=True)
        print(f"{utc()} round {rnd}: {st['state']} after {time.monotonic() - t0:.1f}s", flush=True)


if __name__ == "__main__":
    main()
