# Shortcuts for the common tasks. `make` or `make help` lists them.
# Every target is a thin wrapper around a command that the documentation also shows.

VENV ?= .venv
PY   := $(VENV)/bin/python
export FLHUB_DATA_DIR ?= /tmp/agnosticfl/data

.DEFAULT_GOAL := help
.PHONY: help setup setup-dev demo selfcheck test conformance skeleton docs-check check clean

help:  ## list the targets
	@awk -F':.*## ' '/^[a-z-]+:.*## /{printf "  make %-12s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

setup:  ## create .venv with the pinned versions (needs uv)
	bash scripts/setup.sh $(VENV)

setup-dev:  ## the same, plus pandas for the complete unit-test set
	bash scripts/setup.sh --dev $(VENV)

demo:  ## run the whole hub on this machine: mock adapter, 3 rounds, equivalence check
	$(PY) -m hub demo

selfcheck:  ## print the determinism digest of this machine
	$(PY) -m flhub_core.selfcheck

test:  ## unit tests
	$(PY) -m pytest

conformance:  ## adapter conformance suite against the mock adapter
	$(PY) -m pytest tests/conformance --adapter mock

skeleton:  ## new-framework skeleton against the conformance suite
	PATH="$(CURDIR)/$(VENV)/bin:$$PATH" bash examples/new-framework/check.sh

docs-check:  ## every relative link and image in the documentation resolves
	$(PY) scripts/docs/check_links.py

check: selfcheck test conformance skeleton docs-check  ## everything that continuous integration runs, plus the link check

clean:  ## remove the demo's working directory and Python caches (keeps .venv)
	rm -rf /tmp/agnosticfl .pytest_cache
	find . -name __pycache__ -not -path './$(VENV)/*' -prune -exec rm -rf {} +
