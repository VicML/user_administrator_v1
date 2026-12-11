#!/usr/bin/env bash
set -euo pipefail

terraform fmt -check -recursive infra

for root in infra/bootstrap infra/platform infra/service infra/ci; do
  terraform -chdir="$root" init -backend=false -lockfile=readonly
  terraform -chdir="$root" validate
  terraform -chdir="$root" test
done
