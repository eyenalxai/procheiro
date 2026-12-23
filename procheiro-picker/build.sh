#!/bin/sh
# Builds the Procheiro picker in an isolated temporary workspace.
#
# The installed Blood 0.0.19 cannot compile the external fetched `ui` package C
# sources in the root workspace (header path confinement and -fno-gnu-inline-asm),
# so this script copies the local Blood source packages at BLOOD_SRC into a
# temporary workspace together with procheiro-core/procheiro-picker and compiles
# with the BLOOD_CC wrapper (default $HOME/.local/bin/wgpu-cc).
#
# Usage: procheiro-picker/build.sh [-o OUT] [--verify]
#   -o OUT    output binary path (default: <repo>/bin/procheiro-picker)
#   --verify  run blood check, test, and lint for procheiro-picker before building
#
# Environment:
#   BLOOD_SRC           local Blood checkout with pkg/ui, pkg/abi, pkg/toml
#                       (default /home/ulezot/Projects/other/blood; override for
#                       other checkouts)
#   BLOOD_CC            compiler wrapper adding wgpu-native v29 flags
#                       (default $HOME/.local/bin/wgpu-cc)
#   PROCHEIRO_BUILD_TMP temporary workspace parent (default /tmp/opencode)
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$ROOT/.." && pwd)
BLOOD_SRC="${BLOOD_SRC:-/home/ulezot/Projects/other/blood}"
BLOOD_PKG_ROOT="$BLOOD_SRC/pkg"
BLOOD_CC="${BLOOD_CC:-$HOME/.local/bin/wgpu-cc}"
OUT="$REPO_ROOT/bin/procheiro-picker"
VERIFY=0

usage() {
    echo "usage: $0 [-o OUT] [--verify]" >&2
}

while [ $# -gt 0 ]; do
    case "$1" in
        -o)
            [ $# -ge 2 ] || { usage; exit 2; }
            OUT="$2"
            shift 2
            ;;
        --verify)
            VERIFY=1
            shift
            ;;
        -h|--help)
            echo "usage: $0 [-o OUT] [--verify]"
            exit 0
            ;;
        *)
            echo "unknown argument: $1" >&2
            usage
            exit 2
            ;;
    esac
done

case "$OUT" in
    /*) ;;
    *) OUT="$PWD/$OUT" ;;
esac

command -v blood >/dev/null 2>&1 || { echo "missing blood on PATH" >&2; exit 2; }
[ -x "$BLOOD_CC" ] || { echo "missing BLOOD_CC wrapper: $BLOOD_CC" >&2; exit 2; }
[ -d "$BLOOD_PKG_ROOT/ui" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/ui" >&2; exit 2; }
[ -d "$BLOOD_PKG_ROOT/abi" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/abi" >&2; exit 2; }
[ -d "$BLOOD_PKG_ROOT/toml" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/toml" >&2; exit 2; }

WORK_BASE="${PROCHEIRO_BUILD_TMP:-/tmp/opencode}"
mkdir -p "$WORK_BASE"
WORK=$(mktemp -d "$WORK_BASE/procheiro-picker-build.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

WS="$WORK/ws"
mkdir -p "$WS/pkg"
cp -a "$BLOOD_PKG_ROOT/abi" "$BLOOD_PKG_ROOT/ui" "$BLOOD_PKG_ROOT/toml" "$WS/pkg/"
MEMBERS='"procheiro-core", "procheiro-picker", "pkg/abi", "pkg/ui", "pkg/ui/authority", "pkg/ui/doc", "pkg/ui/handoff", "pkg/ui/render_plan", "pkg/ui/tokens", "pkg/toml"'
if [ -d "$BLOOD_PKG_ROOT/verify" ]; then
    cp -a "$BLOOD_PKG_ROOT/verify" "$WS/pkg/"
    MEMBERS="$MEMBERS, \"pkg/verify\""
fi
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
cat > "$WS/workspace.blood" <<WSF
Workspace {
    members: [$MEMBERS]
    grants: [
        Grant { via: ["sql.sqlite", "bsqlite"], caps: [.Clock, .Fs, .Stdio] }
    ]
}
WSF

cd "$WS"
if [ "$VERIFY" = 1 ]; then
    echo "== health: picker workspace=$WS blood_src=$BLOOD_SRC"
    BLOOD_CC="$BLOOD_CC" blood check procheiro-picker
    BLOOD_CC="$BLOOD_CC" blood test procheiro-picker
    BLOOD_CC="$BLOOD_CC" blood lint procheiro-picker
fi

BLOOD_CC="$BLOOD_CC" blood build procheiro-picker -o "$WORK/picker"
[ -x "$WORK/picker" ] || { echo "picker build did not produce an executable" >&2; exit 1; }
mkdir -p "$(dirname -- "$OUT")"
cp "$WORK/picker" "$OUT"
chmod 0755 "$OUT"
echo "picker built: $OUT"
