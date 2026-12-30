#!/usr/bin/env bash
# Verify the pinned Blood toolchain, sync the pinned Blood source packages, and
# prepare the host compiler wrapper for local builds.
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
procheiro_setup_wgpu_cc
procheiro_ensure_pkgs

printf 'bootstrap: ready (blood=%s, pkg=%s, cc=%s)\n' \
  "$PROCHEIRO_BLOOD_VERSION" "${PROCHEIRO_BLOOD_COMMIT:0:10}" "$BLOOD_CC"
