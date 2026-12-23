#!/bin/sh
# Verifies the Procheiro picker in an isolated workspace.
#
# The installed Blood 0.0.19 cannot compile the external fetched `ui` C sources
# (inline assembly flags and header path confinement), so this script copies the
# local Blood source packages into a temporary workspace, builds with BLOOD_CC
# (default $HOME/.local/bin/wgpu-cc), and runs picker check, tests, lint, build,
# and the live Hyprland layer-shell smoke.
#
# Prerequisites:
#   - Blood 0.0.19 on PATH
#   - local Blood checkout with pkg/ui and pkg/toml at BLOOD_SRC (default /home/ulezot/Projects/other/blood)
#   - BLOOD_CC compiler wrapper at $HOME/.local/bin/wgpu-cc
#   - Hyprland session with hyprctl and wtype, python3, and WAYLAND_DISPLAY for live smoke
#
# Environment overrides: BLOOD_SRC, BLOOD_CC, PROCHEIRO_VERIFY_TMP (default /tmp/opencode).
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$ROOT/.." && pwd)
BLOOD_SRC="${BLOOD_SRC:-/home/ulezot/Projects/other/blood}"
BLOOD_PKG_ROOT="$BLOOD_SRC/pkg"
BLOOD_CC="${BLOOD_CC:-$HOME/.local/bin/wgpu-cc}"

command -v blood >/dev/null 2>&1 || { echo "missing blood on PATH" >&2; exit 2; }
[ -x "$BLOOD_CC" ] || { echo "missing BLOOD_CC wrapper: $BLOOD_CC" >&2; exit 2; }
[ -d "$BLOOD_PKG_ROOT/ui" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/ui" >&2; exit 2; }
[ -d "$BLOOD_PKG_ROOT/toml" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/toml" >&2; exit 2; }

WORK_BASE="${PROCHEIRO_VERIFY_TMP:-/tmp/opencode}"
mkdir -p "$WORK_BASE"
WORK=$(mktemp -d "$WORK_BASE/proch19-verify.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

WS="$WORK/ws"
mkdir -p "$WS/pkg"
cp -a "$BLOOD_PKG_ROOT/abi" "$BLOOD_PKG_ROOT/ui" "$BLOOD_PKG_ROOT/toml" "$WS/pkg/"
[ -d "$BLOOD_PKG_ROOT/verify" ] && cp -a "$BLOOD_PKG_ROOT/verify" "$WS/pkg/"
tar -C "$REPO_ROOT" --exclude='.blood' -cf - procheiro-core procheiro-picker package.lock | tar -C "$WS" -xf -

cat > "$WS/procheiro-picker/package.blood" <<'PKG'
Package {
    name: "procheiro-picker"
    version: "0.1.0"
    src: "."
    entry: "procheiro_picker.main"
    deps: [
        Dep { name: "procheiro-core", source: .Path { path: "../procheiro-core" }, caps: [.Clock, .Fs, .Stdio], allow_ffi: true }
        Dep { name: "ui", allow_ffi: true }
        Dep { name: "image", source: .Blood }
        Dep { name: "toml" }
        Dep { name: "ui.tokens" }
    ]
}
PKG
cat > "$WS/workspace.blood" <<'WSF'
Workspace {
    members: ["procheiro-core", "procheiro-picker", "pkg/abi", "pkg/ui", "pkg/ui/authority", "pkg/ui/doc", "pkg/ui/handoff", "pkg/ui/render_plan", "pkg/ui/tokens", "pkg/toml", "pkg/verify"]
    grants: [
        Grant { via: ["sql.sqlite", "bsqlite"], caps: [.Clock, .Fs, .Stdio] }
    ]
}
WSF

cd "$WS"
echo "== health: picker workspace=$WS blood_src=$BLOOD_SRC"
BLOOD_CC="$BLOOD_CC" blood check procheiro-picker
BLOOD_CC="$BLOOD_CC" blood test procheiro-picker
BLOOD_CC="$BLOOD_CC" blood lint procheiro-picker
BLOOD_CC="$BLOOD_CC" blood build procheiro-picker -o "$WORK/picker"

echo "== live smoke: picker=$WORK/picker"
BLOOD_SRC="$BLOOD_SRC" BLOOD_CC="$BLOOD_CC" PICKER_BIN="$WORK/picker" \
    PROCHEIRO_LIVE_TMP="$WORK" "$ROOT/live_smoke.sh"

echo "verify ok: check, test, lint, build, live smoke"
