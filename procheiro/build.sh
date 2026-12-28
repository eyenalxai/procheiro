#!/bin/sh
# Builds the single Procheiro binary (or the scripted compositor) in an
# isolated temporary workspace, runs package checks, or renders the opt-in
# gallery in that same workspace.
#
# Blood 0.0.24 resolves its UI packages as local workspace packages, so this
# script copies the matching Blood v0.0.24 source packages at BLOOD_SRC into a
# temporary workspace together with procheiro-core/procheiro-wayland/procheiro
# and compiles with BLOOD_CC. Inside the Nix dev shell (`nix develop`),
# BLOOD_SRC, BLOOD_CC, and the pinned package cache are provided by the flake;
# outside Nix, set them to a Blood v0.0.24 source checkout and a compiler
# wrapper that adds wgpu-native v29 and UI library include/link flags. The built
# binary links both the UI/wgpu stack and the Blood FFI Wayland data-control
# client. `--compositor` stages only procheiro-wayland and procheiro-compositor
# and needs neither BLOOD_SRC nor the UI packages.
#
# Usage: procheiro/build.sh [-o OUT] [--check] [--verify] [--gallery] [--compositor]
#   -o OUT         output binary path (default: <repo>/bin/procheiro, or
#                  <repo>/bin/procheiro-compositor with --compositor)
#   --check        run blood check, test, and lint for procheiro and compositor
#   --verify       run --check, then build the binary
#   --gallery      render every capture in picker/gallery_manifest.tsv headlessly
#                  (output dir: $PROCHEIRO_GALLERY_OUT or <repo>/bin/ui-gallery)
#   --compositor   build only the Blood scripted compositor package
#
# Environment:
#   BLOOD_SRC           Blood v0.0.24 source checkout with pkg/ui, pkg/abi,
#                       pkg/color, pkg/gpu, pkg/motion, pkg/toml (set by nix develop)
#   BLOOD_CC            compiler wrapper adding wgpu-native v29 and UI library flags
#                       (set by nix develop)
#   PROCHEIRO_BUILD_TMP temporary workspace parent (default: $TMPDIR or /tmp)
#   PROCHEIRO_GALLERY_OUT output directory for --gallery (default: bin/ui-gallery)
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$ROOT/.." && pwd)
BLOOD_SRC="${BLOOD_SRC:-}"
BLOOD_CC="${BLOOD_CC:-}"
OUT="$REPO_ROOT/bin/procheiro"
OUT_SET=0
CHECK=0
VERIFY=0
GALLERY=0
COMPOSITOR=0

usage() {
    echo "usage: $0 [-o OUT] [--check] [--verify] [--gallery] [--compositor]" >&2
}

while [ $# -gt 0 ]; do
    case "$1" in
        -o)
            [ $# -ge 2 ] || { usage; exit 2; }
            OUT="$2"
            OUT_SET=1
            shift 2
            ;;
        --check)
            CHECK=1
            shift
            ;;
        --verify)
            VERIFY=1
            shift
            ;;
        --gallery)
            GALLERY=1
            shift
            ;;
        --compositor)
            COMPOSITOR=1
            shift
            ;;
        -h|--help)
            echo "usage: $0 [-o OUT] [--check] [--verify] [--gallery] [--compositor]"
            exit 0
            ;;
        *)
            echo "unknown argument: $1" >&2
            usage
            exit 2
            ;;
    esac
done

if [ "$GALLERY" = 1 ] && { [ "$CHECK" = 1 ] || [ "$VERIFY" = 1 ]; }; then
    echo "--gallery cannot be combined with --check or --verify" >&2
    exit 2
fi
if [ "$COMPOSITOR" = 1 ] && { [ "$CHECK" = 1 ] || [ "$VERIFY" = 1 ] || [ "$GALLERY" = 1 ]; }; then
    echo "--compositor cannot be combined with --check, --verify, or --gallery" >&2
    exit 2
fi
if [ "$CHECK" = 1 ] && [ "$VERIFY" = 1 ]; then
    echo "--check and --verify are mutually exclusive" >&2
    exit 2
fi
if [ "$GALLERY" = 1 ] && [ "$OUT_SET" = 1 ]; then
    echo "-o cannot be used with --gallery; set PROCHEIRO_GALLERY_OUT instead" >&2
    exit 2
fi
if [ "$CHECK" = 1 ] && [ "$OUT_SET" = 1 ]; then
    echo "-o cannot be used with --check" >&2
    exit 2
fi

if [ "$COMPOSITOR" = 1 ] && [ "$OUT_SET" = 0 ]; then
    OUT="$REPO_ROOT/bin/procheiro-compositor"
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
GALLERY_MANIFEST="$ROOT/picker/gallery_manifest.tsv"
. "$ROOT/harness/gallery_manifest.sh"

command -v blood >/dev/null 2>&1 || { echo "missing blood on PATH (run inside 'nix develop')" >&2; exit 2; }
[ -n "$BLOOD_CC" ] || { echo "missing BLOOD_CC; run inside 'nix develop' or set BLOOD_CC to an executable compiler wrapper" >&2; exit 2; }
[ -x "$BLOOD_CC" ] || { echo "BLOOD_CC is not executable: $BLOOD_CC" >&2; exit 2; }
BLOOD_PKG_ROOT=""
if [ "$COMPOSITOR" != 1 ]; then
    [ -n "$BLOOD_SRC" ] || { echo "missing BLOOD_SRC; run inside 'nix develop' or set BLOOD_SRC to a Blood v0.0.24 source checkout" >&2; exit 2; }
    BLOOD_PKG_ROOT="$BLOOD_SRC/pkg"
    [ -d "$BLOOD_PKG_ROOT/ui" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/ui" >&2; exit 2; }
    [ -d "$BLOOD_PKG_ROOT/abi" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/abi" >&2; exit 2; }
    [ -d "$BLOOD_PKG_ROOT/color" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/color" >&2; exit 2; }
    [ -d "$BLOOD_PKG_ROOT/gpu" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/gpu" >&2; exit 2; }
    [ -d "$BLOOD_PKG_ROOT/motion" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/motion" >&2; exit 2; }
    [ -d "$BLOOD_PKG_ROOT/toml" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/toml" >&2; exit 2; }
fi

WORK_BASE="${PROCHEIRO_BUILD_TMP:-${TMPDIR:-/tmp}}"
mkdir -p "$WORK_BASE"
WORK=$(mktemp -d "$WORK_BASE/procheiro-build.XXXXXX")
cleanup() {
    chmod -R u+w "$WORK" 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT

WS="$WORK/ws"
mkdir -p "$WS"
if [ "$COMPOSITOR" = 1 ]; then
    tar -C "$REPO_ROOT" --exclude='.blood' -cf - procheiro-wayland procheiro-compositor | tar -C "$WS" -xf -
    chmod -R u+w "$WS"
    cat > "$WS/workspace.blood" <<WSF
Workspace {
    members: ["procheiro-wayland", "procheiro-compositor"]
}
WSF
else
    mkdir -p "$WS/pkg"
    cp -a "$BLOOD_PKG_ROOT/abi" "$BLOOD_PKG_ROOT/color" "$BLOOD_PKG_ROOT/gpu" "$BLOOD_PKG_ROOT/motion" "$BLOOD_PKG_ROOT/ui" "$BLOOD_PKG_ROOT/toml" "$WS/pkg/"
    MEMBERS='"procheiro-core", "procheiro-wayland", "procheiro-compositor", "procheiro", "pkg/abi", "pkg/color", "pkg/gpu", "pkg/motion", "pkg/ui", "pkg/ui/authority", "pkg/ui/doc", "pkg/ui/handoff", "pkg/ui/render_plan", "pkg/ui/tokens", "pkg/toml"'
    if [ -d "$BLOOD_PKG_ROOT/verify" ]; then
        cp -a "$BLOOD_PKG_ROOT/verify" "$WS/pkg/"
        MEMBERS="$MEMBERS, \"pkg/verify\""
    fi
    tar -C "$REPO_ROOT" --exclude='.blood' -cf - procheiro-core procheiro-wayland procheiro-compositor procheiro package.lock | tar -C "$WS" -xf -
    chmod -R u+w "$WS"

    cat > "$WS/workspace.blood" <<WSF
Workspace {
    members: [$MEMBERS]
    grants: [
        Grant { via: ["sql.sqlite", "bsqlite"], caps: [.Clock, .Fs, .Stdio] }
    ]
}
WSF
fi

cd "$WS"
if [ "$COMPOSITOR" = 1 ]; then
    BLOOD_CC="$BLOOD_CC" blood build procheiro-compositor -o "$WORK/procheiro-compositor" || {
        echo "procheiro-compositor build failed" >&2
        exit 1
    }
    [ -x "$WORK/procheiro-compositor" ] || { echo "compositor build did not produce an executable" >&2; exit 1; }
    mkdir -p "$(dirname -- "$OUT")"
    cp "$WORK/procheiro-compositor" "$OUT"
    chmod 0755 "$OUT"
    echo "procheiro-compositor built: $OUT"
    exit 0
fi
if [ "$GALLERY" = 1 ]; then
    manifest_validate || exit 1
    mkdir -p "$GALLERY_OUT"
    rm -f "$GALLERY_OUT"/*.png
    env -u WAYLAND_DISPLAY -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE \
        PROCHEIRO_GALLERY_OUT="$GALLERY_OUT" BLOOD_NO_VERDICT_CACHE=1 BLOOD_JOBS=1 \
        BLOOD_CC="$BLOOD_CC" blood test procheiro -k gallery --show-output
    gallery_verify_output "$GALLERY_OUT" || exit 1
    ls -1 "$GALLERY_OUT"/*.png | sort
    exit 0
fi
if [ "$CHECK" = 1 ] || [ "$VERIFY" = 1 ]; then
    echo "== health: procheiro workspace=$WS blood_src=$BLOOD_SRC"
    BLOOD_CC="$BLOOD_CC" blood check procheiro
    BLOOD_CC="$BLOOD_CC" blood check procheiro-compositor
    BLOOD_CC="$BLOOD_CC" blood test procheiro
    BLOOD_CC="$BLOOD_CC" blood test procheiro-compositor
    BLOOD_CC="$BLOOD_CC" blood lint procheiro
    BLOOD_CC="$BLOOD_CC" blood lint procheiro-compositor
    if [ "$CHECK" = 1 ]; then
        echo "procheiro checks ok"
        exit 0
    fi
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
