#!/usr/bin/env bash
set -euo pipefail

bash ci/verify_release_static.sh
bash ci/run_emulated_release_checks.sh
