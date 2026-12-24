#!/bin/sh
# Verifies the single Procheiro binary in an isolated workspace.
#
# The installed Blood 0.0.19 cannot compile the external fetched `ui` C sources
# (inline assembly flags and header path confinement), so build.sh copies the
# local Blood source packages into a temporary workspace, builds with BLOOD_CC
# (default $HOME/.local/bin/wgpu-cc), and this script runs procheiro check, tests,
# lint, build, and the live Hyprland layer-shell smoke against a fake daemon.
#
# Prerequisites:
#   - Blood 0.0.19 on PATH
#   - local Blood checkout with pkg/ui, pkg/abi, and pkg/toml at BLOOD_SRC
#     (default /home/ulezot/Projects/other/blood)
#   - BLOOD_CC compiler wrapper at $HOME/.local/bin/wgpu-cc
#   - Hyprland session with hyprctl and wtype, python3, and WAYLAND_DISPLAY for live smoke
#
# Environment overrides: BLOOD_SRC, BLOOD_CC, PROCHEIRO_BUILD_TMP (default /tmp/opencode).
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BLOOD_SRC="${BLOOD_SRC:-/home/ulezot/Projects/other/blood}"
BLOOD_CC="${BLOOD_CC:-$HOME/.local/bin/wgpu-cc}"

WORK_BASE="${PROCHEIRO_BUILD_TMP:-/tmp/opencode}"
mkdir -p "$WORK_BASE"
WORK=$(mktemp -d "$WORK_BASE/procheiro-verify.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

BLOOD_SRC="$BLOOD_SRC" BLOOD_CC="$BLOOD_CC" PROCHEIRO_BUILD_TMP="$WORK" \
    "$ROOT/build.sh" --verify -o "$WORK/procheiro"

echo "== live smoke: procheiro=$WORK/procheiro"
BLOOD_SRC="$BLOOD_SRC" BLOOD_CC="$BLOOD_CC" PROCHEIRO_BIN="$WORK/procheiro" \
    PROCHEIRO_LIVE_TMP="$WORK" "$ROOT/harness/live_smoke.sh"

echo "verify ok: check, test, lint, build, live smoke"
