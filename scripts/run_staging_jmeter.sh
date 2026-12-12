#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_PLAN="$REPO_ROOT/load-tests/staging-create-and-read-10-users.jmx"

JMETER_VERSION=5.6.3
JMETER_SHA512=5978a1a35edb5a7d428e270564ff49d2b1b257a65e17a759d259a9283fc17093e522fe46f474a043864aea6910683486340706d745fcdf3db1505fd71e689083

version_at_least_563() {
  local version="$1"
  local major minor patch
  IFS=. read -r major minor patch <<<"$version"
  [[ "${major:-0}" -gt 5 ]] ||
    { [[ "${major:-0}" -eq 5 ]] && { [[ "${minor:-0}" -gt 6 ]] || { [[ "${minor:-0}" -eq 6 ]] && [[ "${patch:-0}" -ge 3 ]]; }; }; }
}

JMETER_BIN=""
if command -v jmeter >/dev/null 2>&1; then
  INSTALLED_VERSION="$(jmeter --version 2>&1 | grep -Eo 'JMeter Version [0-9]+\.[0-9]+\.[0-9]+' | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | tail -n 1 || true)"
  if [[ -n "$INSTALLED_VERSION" ]] && version_at_least_563 "$INSTALLED_VERSION"; then
    JMETER_BIN="$(command -v jmeter)"
  fi
fi

if [[ -z "$JMETER_BIN" ]]; then
  if ! command -v java >/dev/null 2>&1; then
    printf '%s\n' \
      'ERROR: Java is required to run Apache JMeter.' \
      'On Debian or Ubuntu, install it with:' \
      '  sudo apt-get update && sudo apt-get install -y openjdk-17-jre-headless' >&2
    exit 2
  fi
  for utility in curl tar sha512sum; do
    if ! command -v "$utility" >/dev/null 2>&1; then
      printf 'ERROR: %s is required to download and verify Apache JMeter.\n' "$utility" >&2
      exit 2
    fi
  done

  CACHE_ROOT="${XDG_CACHE_HOME:-${HOME}/.cache}"
  JMETER_HOME="$CACHE_ROOT/apache-jmeter-$JMETER_VERSION"
  JMETER_BIN="$JMETER_HOME/bin/jmeter"
  if [[ ! -x "$JMETER_BIN" ]]; then
    mkdir -p "$CACHE_ROOT"
    DOWNLOAD_DIR="$(mktemp -d "$CACHE_ROOT/jmeter-download.XXXXXX")"
    trap 'rm -rf "$DOWNLOAD_DIR"' EXIT
    ARCHIVE="$DOWNLOAD_DIR/apache-jmeter-$JMETER_VERSION.tgz"
    printf 'Downloading Apache JMeter %s to the user cache...\n' "$JMETER_VERSION"
    curl --fail --location --silent --show-error \
      "https://archive.apache.org/dist/jmeter/binaries/apache-jmeter-$JMETER_VERSION.tgz" \
      --output "$ARCHIVE"
    printf '%s  %s\n' "$JMETER_SHA512" "$ARCHIVE" | sha512sum --check --status || {
      printf '%s\n' 'ERROR: Apache JMeter archive checksum verification failed.' >&2
      exit 2
    }
    tar -xzf "$ARCHIVE" -C "$CACHE_ROOT"
    rm -rf "$DOWNLOAD_DIR"
    trap - EXIT
  fi
fi

if ! command -v python3 >/dev/null 2>&1; then
  printf '%s\n' 'ERROR: python3 is required to check the JMeter results.' >&2
  exit 2
fi
if [[ ! -f "$TEST_PLAN" ]]; then
  printf 'ERROR: JMeter test plan not found: %s\n' "$TEST_PLAN" >&2
  exit 2
fi

if [[ -z "${STAGING_API_URL:-}" ]]; then
  read -r -p 'Staging API base URL (https://...): ' STAGING_API_URL
  export STAGING_API_URL
fi
if [[ "$STAGING_API_URL" != https://* ]]; then
  printf '%s\n' 'ERROR: STAGING_API_URL must start with https://.' >&2
  exit 2
fi
if [[ -z "${STAGING_CLIENT_ID:-}" || -z "${STAGING_CLIENT_SECRET:-}" ]]; then
  read -r -p 'Staging client credentials are missing. Create a new test client and secret in Firestore now? [y/N] ' CREATE_CLIENT
  case "${CREATE_CLIENT,,}" in
    y|yes)
      if [[ -z "${STAGING_CLIENT_ID:-}" ]]; then
        DEFAULT_CLIENT_ID="staging-jmeter-$(date -u +%Y%m%dT%H%M%SZ)-$$"
        read -r -p "New client ID [$DEFAULT_CLIENT_ID]: " STAGING_CLIENT_ID
        STAGING_CLIENT_ID="${STAGING_CLIENT_ID:-$DEFAULT_CLIENT_ID}"
      fi
      PROVISIONED="$("$REPO_ROOT/scripts/provision_staging_jmeter_client.sh" "$STAGING_CLIENT_ID")"
      STAGING_CLIENT_SECRET="$(printf '%s' "$PROVISIONED" | python3 -c 'import json,sys; print(json.load(sys.stdin)["client_secret"])')"
      unset PROVISIONED
      export STAGING_CLIENT_ID STAGING_CLIENT_SECRET
      ;;
    *)
      if [[ -z "${STAGING_CLIENT_ID:-}" ]]; then
        read -r -p 'Existing staging OAuth client ID: ' STAGING_CLIENT_ID
        export STAGING_CLIENT_ID
      fi
      if [[ -z "${STAGING_CLIENT_SECRET:-}" ]]; then
        read -r -s -p 'Existing staging OAuth client secret: ' STAGING_CLIENT_SECRET
        printf '\n'
        export STAGING_CLIENT_SECRET
      fi
      ;;
  esac
fi
if [[ -z "$STAGING_CLIENT_ID" || -z "$STAGING_CLIENT_SECRET" ]]; then
  printf '%s\n' 'ERROR: Both the staging client ID and secret are required.' >&2
  exit 2
fi

TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
JTL_OUTPUT="${JTL_OUTPUT:-${TMPDIR:-/tmp}/staging-create-read-users-$TIMESTAMP.jtl}"
JMETER_LOG="${JMETER_LOG:-${TMPDIR:-/tmp}/staging-create-read-users-$TIMESTAMP.log}"

printf 'Running staging JMeter scenario against %s\n' "$STAGING_API_URL"
printf 'JTL results: %s\nJMeter log: %s\n' "$JTL_OUTPUT" "$JMETER_LOG"

set +e
"$JMETER_BIN" -n \
  -t "$TEST_PLAN" \
  -l "$JTL_OUTPUT" \
  -j "$JMETER_LOG" \
  -Jjmeter.save.saveservice.output_format=xml
JMETER_STATUS=$?
set -e

unset STAGING_CLIENT_SECRET

if [[ $JMETER_STATUS -ne 0 ]]; then
  printf 'ERROR: JMeter exited with status %s. Review %s\n' "$JMETER_STATUS" "$JMETER_LOG" >&2
  exit "$JMETER_STATUS"
fi

python3 - "$JTL_OUTPUT" <<'PY'
import sys
import xml.etree.ElementTree as ET

path = sys.argv[1]
root = ET.parse(path).getroot()
samples = [node for node in root.iter() if node.tag in {"sample", "httpSample"}]
failed = [sample for sample in samples if sample.attrib.get("s", "true").lower() != "true"]
print(f"JMeter samples: {len(samples)} total, {len(failed)} failed")
if failed:
    for sample in failed:
        print(
            f"FAILED: {sample.attrib.get('lb', 'unknown sample')} "
            f"(HTTP {sample.attrib.get('rc', 'unknown')})",
            file=sys.stderr,
        )
    raise SystemExit(1)
PY

printf '%s\n' 'Staging JMeter scenario completed successfully.'
