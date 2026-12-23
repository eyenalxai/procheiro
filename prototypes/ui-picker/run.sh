#!/bin/sh
# Throwaway PROCH-10 runner: assemble a temp workspace from Blood's needed packages and launch.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BLOOD_SRC="${BLOOD_SRC:-/home/ulezot/Projects/other/blood}"
BLOOD_CC="${BLOOD_CC:-$HOME/.local/bin/wgpu-cc}"
TMP="${TMPDIR:-/tmp}/proch10-picker"
WS="$TMP/ws"
BIN="$TMP/picker"
DB="$TMP/blood-db"

command -v blood >/dev/null 2>&1 || { echo "blood is required" >&2; exit 1; }
[ -x "$BLOOD_CC" ] || { echo "missing $BLOOD_CC (install wgpu-native v29 and the wrapper)" >&2; exit 1; }
[ -d "$BLOOD_SRC/pkg/ui" ] || { echo "BLOOD_SRC=$BLOOD_SRC has no pkg/ui" >&2; exit 1; }

rm -rf "$WS"
mkdir -p "$WS/pkg" "$WS/picker"
cp -a "$BLOOD_SRC/pkg/abi" "$WS/pkg/abi"
cp -a "$BLOOD_SRC/pkg/ui" "$WS/pkg/ui"
cp -a "$BLOOD_SRC/pkg/verify" "$WS/pkg/verify"
cp "$ROOT/package.blood" "$ROOT/main.blood" "$WS/picker/"
cat > "$WS/workspace.blood" <<'EOF'
Workspace { members: ["picker", "pkg/abi", "pkg/ui", "pkg/ui/authority", "pkg/ui/doc", "pkg/ui/handoff", "pkg/ui/render_plan", "pkg/ui/tokens", "pkg/verify"] }
EOF

cd "$WS"
BLOOD_CC="$BLOOD_CC" blood --db "$DB" build picker.main -o "$BIN"

exec "$BIN"
