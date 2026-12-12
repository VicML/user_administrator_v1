#!/usr/bin/env bash
set -euo pipefail

firebase emulators:exec \
  --only firestore \
  --project user-admin-ci \
  'bash ci/verify_release_emulated.sh'
