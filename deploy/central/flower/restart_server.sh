#!/usr/bin/env bash
# Robustness test: restart ONLY the Flower framework server on central (the SuperLink), not the adapter.
#   bash deploy/central/flower/restart_server.sh [--kill]     # default SIGTERM; --kill = SIGKILL
# The SuperLink comes back with its state (--database: runs, node ids); the SuperNodes reconnect
# by themselves and the adapter relaunches the relay run it lost. Returns once the server side is
# HEALTHY with a new relay run; prints UTC times: signal, SuperLink up, healed.
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac  # --help prints the header above
exec bash "$(dirname "$0")/restart.sh" superlink "$@"
