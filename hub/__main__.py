"""python -m hub: the same as the `flhub` command (hub/cli.py)."""

import sys

from .cli import main

sys.exit(main())
