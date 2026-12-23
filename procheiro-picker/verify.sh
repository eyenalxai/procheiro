#!/bin/sh
# Verifies the Procheiro picker in an isolated workspace.
#
# The installed Blood 0.0.19 cannot compile the external fetched `ui` C sources
# (inline assembly flags and header path confinement), so build.sh copies the
# local Blood source packages into a temporary workspace, builds with BLOOD_CC
# (default $HOME/.local/bin/wgpu-cc), and this script runs picker check, tests,
# lint, build, and the live Hyprland layer-shell smoke.
#
# Prerequisites:
#   - Blood 0.0.19 on PATH
#   - local Blood checkout with pkg/ui, pkg/abi, and pkg/toml at BLOOD_SRC
#     (default /home/ulezot/Projects/other/blood)
#   - BLOOD_CC compiler wrapper at $HOME/.local/bin/wgpu-cc
#   - Hyprland session with hyprctl and wtype, python3, and WAYLAND_DISPLAY for live smoke
#
# Environment overrides: BLOOD_SRC, BLOOD_CC, PROCHEIRO_VERIFY_TMP (default /tmp/opencode).
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BLOOD_SRC="${BLOOD_SRC:-/home/ulezot/Projects/other/blood}"
BLOOD_CC="${BLOOD_CC:-$HOME/.local/bin/wgpu-cc}"

WORK_BASE="${PROCHEIRO_VERIFY_TMP:-/tmp/opencode}"
mkdir -p "$WORK_BASE"
WORK=$(mktemp -d "$WORK_BASE/proch19-verify.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

BLOOD_SRC="$BLOOD_SRC" BLOOD_CC="$BLOOD_CC" PROCHEIRO_BUILD_TMP="${PROCHEIRO_BUILD_TMP:-$WORK}" \
    "$ROOT/build.sh" --verify -o "$WORK/picker"

echo "== live smoke: picker=$WORK/picker"
BLOOD_SRC="$BLOOD_SRC" BLOOD_CC="$BLOOD_CC" PICKER_BIN="$WORK/picker" \
    PROCHEIRO_LIVE_TMP="$WORK" "$ROOT/live_smoke.sh"

echo "verify ok: check, test, lint, build, live smoke"
