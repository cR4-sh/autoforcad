#!/usr/bin/env python3
import os
import sys
from pathlib import Path

if __name__ == "__main__":
    python = str(Path(__file__).resolve().parents[1] / "venv/bin/python")
    if sys.executable != python:
        os.execv(python, [python, *sys.argv])

    from cli import cli

    cli()
