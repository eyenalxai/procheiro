#!/bin/sh
# Builds the single Procheiro binary in an isolated temporary workspace, or
# renders the opt-in headless picker gallery in that same workspace.
#
# The installed Blood 0.0.24 UI packages resolve to local workspace packages, so
# this script copies the matching local Blood source packages at BLOOD_SRC into a
# temporary workspace together with procheiro-core/procheiro and compiles with
# the BLOOD_CC wrapper (default $HOME/.local/bin/wgpu-cc). The built binary links
# both the UI/wgpu-native stack and the Wayland data-control shim.
#
# Usage: procheiro/build.sh [-o OUT] [--verify] [--gallery]
#   -o OUT         output binary path (default: <repo>/bin/procheiro)
#   --verify       run blood check, test, and lint for procheiro before building
#   --gallery      render the headless picker gallery PNGs instead of building
#                  (output dir: $PROCHEIRO_GALLERY_OUT or <repo>/bin/ui-gallery)
#
# Environment:
#   BLOOD_SRC           local Blood 0.0.24 checkout with pkg/ui, pkg/abi, pkg/color,
#                       pkg/gpu, pkg/motion, pkg/toml (default
#                       /home/ulezot/Projects/other/blood; override for other
#                       checkouts)
#   BLOOD_CC            compiler wrapper adding wgpu-native v29 flags
#                       (default $HOME/.local/bin/wgpu-cc)
#   PROCHEIRO_BUILD_TMP temporary workspace parent (default /tmp/opencode)
#   PROCHEIRO_GALLERY_OUT output directory for --gallery (default bin/ui-gallery)
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$ROOT/.." && pwd)
BLOOD_SRC="${BLOOD_SRC:-/home/ulezot/Projects/other/blood}"
BLOOD_PKG_ROOT="$BLOOD_SRC/pkg"
BLOOD_CC="${BLOOD_CC:-$HOME/.local/bin/wgpu-cc}"
OUT="$REPO_ROOT/bin/procheiro"
OUT_SET=0
VERIFY=0
GALLERY=0

usage() {
    echo "usage: $0 [-o OUT] [--verify] [--gallery]" >&2
}

while [ $# -gt 0 ]; do
    case "$1" in
        -o)
            [ $# -ge 2 ] || { usage; exit 2; }
            OUT="$2"
            OUT_SET=1
            shift 2
            ;;
        --verify)
            VERIFY=1
            shift
            ;;
        --gallery)
            GALLERY=1
            shift
            ;;
        -h|--help)
            echo "usage: $0 [-o OUT] [--verify] [--gallery]"
            exit 0
            ;;
        *)
            echo "unknown argument: $1" >&2
            usage
            exit 2
            ;;
    esac
done

if [ "$GALLERY" = 1 ] && [ "$VERIFY" = 1 ]; then
    echo "--gallery and --verify are mutually exclusive" >&2
    exit 2
fi
if [ "$GALLERY" = 1 ] && [ "$OUT_SET" = 1 ]; then
    echo "-o cannot be used with --gallery; set PROCHEIRO_GALLERY_OUT instead" >&2
    exit 2
fi

case "$OUT" in
    /*) ;;
    *) OUT="$PWD/$OUT" ;;
esac
GALLERY_OUT="${PROCHEIRO_GALLERY_OUT:-$REPO_ROOT/bin/ui-gallery}"
case "$GALLERY_OUT" in
    /*) ;;
    *) GALLERY_OUT="$PWD/$GALLERY_OUT" ;;
esac

command -v blood >/dev/null 2>&1 || { echo "missing blood on PATH" >&2; exit 2; }
[ -x "$BLOOD_CC" ] || { echo "missing BLOOD_CC wrapper: $BLOOD_CC" >&2; exit 2; }
[ -d "$BLOOD_PKG_ROOT/ui" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/ui" >&2; exit 2; }
[ -d "$BLOOD_PKG_ROOT/abi" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/abi" >&2; exit 2; }
[ -d "$BLOOD_PKG_ROOT/color" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/color" >&2; exit 2; }
[ -d "$BLOOD_PKG_ROOT/gpu" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/gpu" >&2; exit 2; }
[ -d "$BLOOD_PKG_ROOT/motion" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/motion" >&2; exit 2; }
[ -d "$BLOOD_PKG_ROOT/toml" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/toml" >&2; exit 2; }

WORK_BASE="${PROCHEIRO_BUILD_TMP:-/tmp/opencode}"
mkdir -p "$WORK_BASE"
WORK=$(mktemp -d "$WORK_BASE/procheiro-build.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

WS="$WORK/ws"
mkdir -p "$WS/pkg"
cp -a "$BLOOD_PKG_ROOT/abi" "$BLOOD_PKG_ROOT/color" "$BLOOD_PKG_ROOT/gpu" "$BLOOD_PKG_ROOT/motion" "$BLOOD_PKG_ROOT/ui" "$BLOOD_PKG_ROOT/toml" "$WS/pkg/"
MEMBERS='"procheiro-core", "procheiro", "pkg/abi", "pkg/color", "pkg/gpu", "pkg/motion", "pkg/ui", "pkg/ui/authority", "pkg/ui/doc", "pkg/ui/handoff", "pkg/ui/render_plan", "pkg/ui/tokens", "pkg/toml"'
if [ -d "$BLOOD_PKG_ROOT/verify" ]; then
    cp -a "$BLOOD_PKG_ROOT/verify" "$WS/pkg/"
    MEMBERS="$MEMBERS, \"pkg/verify\""
fi
tar -C "$REPO_ROOT" --exclude='.blood' -cf - procheiro-core procheiro package.lock | tar -C "$WS" -xf -

cat > "$WS/workspace.blood" <<WSF
Workspace {
    members: [$MEMBERS]
    grants: [
        Grant { via: ["sql.sqlite", "bsqlite"], caps: [.Clock, .Fs, .Stdio] }
    ]
}
WSF

cd "$WS"
if [ "$GALLERY" = 1 ]; then
    mkdir -p "$GALLERY_OUT"
    env -u WAYLAND_DISPLAY -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE \
        PROCHEIRO_GALLERY_OUT="$GALLERY_OUT" BLOOD_NO_VERDICT_CACHE=1 BLOOD_JOBS=1 \
        BLOOD_CC="$BLOOD_CC" blood test procheiro -k gallery --show-output
    ls -1 "$GALLERY_OUT"/*.png | sort
    exit 0
fi
if [ "$VERIFY" = 1 ]; then
    echo "== health: procheiro workspace=$WS blood_src=$BLOOD_SRC"
    BLOOD_CC="$BLOOD_CC" blood check procheiro
    BLOOD_CC="$BLOOD_CC" blood test procheiro
    BLOOD_CC="$BLOOD_CC" blood lint procheiro
fi

BLOOD_CC="$BLOOD_CC" blood build procheiro -o "$WORK/procheiro" || {
    echo "procheiro build failed" >&2
    exit 1
}
[ -x "$WORK/procheiro" ] || { echo "procheiro build did not produce an executable" >&2; exit 1; }
mkdir -p "$(dirname -- "$OUT")"
cp "$WORK/procheiro" "$OUT"
chmod 0755 "$OUT"
echo "procheiro built: $OUT"
