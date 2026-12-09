"""flhub: one command for the hub's entry points.

    flhub demo                      the whole hub on one machine: hub core, mock adapter, a 3-round run, the equivalence check
    flhub run --config C            federated rounds through the adapters      (python -m hub.orchestrator run)
    flhub sim --config C            framework-free reference run               (python -m hub.sim)
    flhub core                      hub core: blob store and model spec        (python -m hub.core)
    flhub mock                      mock adapter: trains its sites in-process  (python -m adapters.mock)
    flhub selfcheck                 determinism digest of this machine         (python -m flhub_core.selfcheck)
    flhub version

Every command except demo and version passes its arguments on unchanged, so `flhub run --help`
shows the options of the orchestrator. The `python -m` forms keep working.
"""

from __future__ import annotations

import argparse
import importlib
import os
import shutil
import socket
import subprocess
import sys
import time
import urllib.request
from importlib import metadata
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]

# command -> (module, function, arguments put in front, one-line help)
COMMANDS = {
    "run": ("hub.orchestrator.__main__", "main", ["run"], "federated rounds through the adapters"),
    "sim": ("hub.sim.__main__", "main", [], "framework-free reference run, equivalence check, replay"),
    "core": ("hub.core.server", "main", [], "hub core: blob store and model spec over HTTP"),
    "mock": ("adapters.mock.service", "main", [], "mock adapter: trains its sites without a framework"),
    "selfcheck": ("flhub_core.selfcheck", "main", [], "determinism digest of this machine"),
}


def _usage() -> str:
    lines = ["usage: flhub <command> [options]", "", "commands:",
             "  demo       the whole hub on one machine, in one command (flhub demo --help)"]
    lines += [f"  {name:<10} {spec[3]}" for name, spec in COMMANDS.items()]
    lines += ["  version    print the installed version", "",
              "`flhub <command> --help` shows the options of a command."]
    return "\n".join(lines)


def _port_free(port: int) -> bool:
    with socket.socket() as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            s.bind(("127.0.0.1", port))
        except OSError:
            return False
    return True


def _pick_port(preferred: int) -> int:
    if _port_free(preferred):
        return preferred
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def _wait_healthy(name: str, url: str, proc: subprocess.Popen, log: Path, timeout: float) -> None:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            break
        try:
            with urllib.request.urlopen(url + "/health", timeout=2):
                return
        except OSError:
            time.sleep(1)
    state = f"exited with code {proc.returncode}" if proc.poll() is not None else f"did not answer within {timeout:.0f} s"
    tail = "\n".join(log.read_text(errors="replace").splitlines()[-15:]) if log.exists() else ""
    raise SystemExit(f"flhub demo: the {name} {state}. Last lines of {log}:\n{tail}")


def demo(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(
        prog="flhub demo",
        description="Run the whole hub on this machine without a federated-learning framework: start a hub core "
                    "and a mock adapter with six example sites, train a few rounds of FedAvg, then repeat the run "
                    "in the framework-free simulation and check that both give the same weights.")
    ap.add_argument("--dir", default="/tmp/agnosticfl", help="working directory: data, logs, runs (default %(default)s)")
    ap.add_argument("--config", default=str(REPO / "configs" / "mock-3r.yaml"),
                    help="run configuration with one mock adapter (default configs/mock-3r.yaml)")
    ap.add_argument("--rounds", type=int, help="number of rounds (default: the configuration's)")
    ap.add_argument("--clean", action="store_true", help="delete the working directory afterwards")
    args = ap.parse_args(argv)

    import yaml  # the orchestrator needs it too; imported here so that `flhub --help` works without it

    root = Path(args.dir).resolve()
    root.mkdir(parents=True, exist_ok=True)
    raw = yaml.safe_load(Path(args.config).read_text())
    if len(raw.get("adapters", [])) != 1:
        raise SystemExit(f"flhub demo: {args.config} must list exactly one adapter (the mock adapter)")
    hub_port, mock_port = _pick_port(8800), _pick_port(8819)
    hub_url, mock_url = f"http://127.0.0.1:{hub_port}", f"http://127.0.0.1:{mock_port}"
    raw["hub_url"] = hub_url
    raw["adapters"][0]["url"] = mock_url
    config = root / Path(args.config).name
    config.write_text(yaml.safe_dump(raw, sort_keys=False))
    runs = root / "runs"
    env = {**os.environ, "FLHUB_DATA_DIR": os.environ.get("FLHUB_DATA_DIR", str(root / "data"))}
    py = [sys.executable, "-m"]

    def step(n: int, text: str) -> None:
        print(f"\n[{n}/4] {text}", flush=True)

    services: list[subprocess.Popen] = []

    def service(name: str, cmd: list[str], url: str, timeout: float) -> None:
        log = root / f"{name.replace(' ', '-')}.log"
        with log.open("w") as fh:
            proc = subprocess.Popen(py + cmd, env=env, cwd=REPO, stdout=fh, stderr=subprocess.STDOUT)
        services.append(proc)
        _wait_healthy(name, url, proc, log, timeout)
        print(f"      {name} is up at {url} (log: {log})", flush=True)

    try:
        step(1, "Starting the hub core")
        service("hub core", ["hub.core", "--port", str(hub_port), "--root", str(root / "hubcore")], hub_url, 60)
        step(2, "Starting the mock adapter (the first start downloads a 4 MB dataset; this can take a minute)")
        service("mock adapter", ["adapters.mock", "--port", str(mock_port), "--hub", hub_url], mock_url, 600)
        step(3, "Running the federation through the adapter")
        run = py + ["hub.orchestrator", "run", "--config", str(config), "--runs-dir", str(runs)]
        if args.rounds:
            run += ["--rounds", str(args.rounds)]
        rc = subprocess.call(run, env=env, cwd=REPO)
        if rc:
            return rc
        latest = runs / f"{raw['name']}-latest"
        step(4, "Repeating the run in the framework-free simulation and comparing the weights of every round")
        sim = py + ["hub.sim", "--config", str(config), "--runs-dir", str(runs), "--compare", str(latest)]
        if args.rounds:
            sim += ["--rounds", str(args.rounds)]
        rc = subprocess.call(sim, env=env, cwd=REPO)
        if rc:
            return rc
        print(f"\nDone. `hashes_equal=True` above means the run through the adapter equals the simulation.\n"
              f"Run directory: {latest}", flush=True)
        return 0
    finally:
        for proc in services:
            proc.terminate()
        for proc in services:
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proc.kill()
        if args.clean:
            shutil.rmtree(root, ignore_errors=True)
        else:
            print(f"Everything is in {root}; remove it with: rm -rf {root}", flush=True)


def main(argv: list[str] | None = None) -> int:
    argv = sys.argv[1:] if argv is None else argv
    if not argv or argv[0] in ("-h", "--help", "help"):
        print(_usage())
        return 0
    cmd, rest = argv[0], argv[1:]
    if cmd in ("version", "--version"):
        print(metadata.version("agnosticfl-hub"))
        return 0
    if cmd == "demo":
        return demo(rest)
    if cmd not in COMMANDS:
        print(f"flhub: unknown command '{cmd}'\n\n{_usage()}", file=sys.stderr)
        return 2
    module, func, prefix, _ = COMMANDS[cmd]
    try:
        entry = getattr(importlib.import_module(module), func)
    except ModuleNotFoundError as exc:
        print(f"flhub {cmd}: the module '{exc.name}' is not installed in this environment. "
              f"Install everything with: bash scripts/setup.sh", file=sys.stderr)
        return 1
    return entry(prefix + rest) or 0


if __name__ == "__main__":
    sys.exit(main())
