#!/usr/bin/env bash
# Verify the required Blood 0.0.24 compiler and BLOOD_CC command, then sync the
# pinned Blood source packages for local builds.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/toolchain.sh
. "$ROOT/scripts/toolchain.sh"

if [ "$#" -gt 0 ]; then
  case "$1" in
    --help|-h)
      printf 'usage: scripts/bootstrap.sh\n'
      exit 0
      ;;
    *)
      printf 'usage: scripts/bootstrap.sh\n' >&2
      exit 2
      ;;
  esac
fi

procheiro_resolve_blood
procheiro_ensure_std_store
procheiro_require_blood_cc
procheiro_ensure_pkgs

printf 'bootstrap: ready (blood=%s, pkg=%s, cc=%s)\n' \
  "$BLOOD" "${PROCHEIRO_BLOOD_COMMIT:0:10}" "$BLOOD_CC"
