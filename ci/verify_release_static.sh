#!/usr/bin/env bash
set -euo pipefail

uv run --project . ruff check .
uv run --project . ruff format --check .
bash ci/verify_terraform.sh
uv run --project . pytest -q
