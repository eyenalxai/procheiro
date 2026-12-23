#!/bin/sh
# Live Hyprland layer-shell smoke for the Procheiro picker.
#
# Builds the picker in a temporary workspace from a local Blood checkout when
# PICKER_BIN is not supplied (external fetched packages cannot link C sources with
# inline assembly or headers outside their package root under the installed Blood
# 0.0.19), opens a fake daemon socket in a temporary runtime directory, verifies
# the layer appears, types into the focused search field with wtype, verifies the
# search query and Changed event, presses Enter to copy, then runs a second picker
# to select the image entry and verify background decode/upload, and finally checks
# that each picker exits and removes its layer. Never touches the real clipboard or
# writes host configuration; all sockets, logs, and runtime files stay in WORK.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$ROOT/.." && pwd)
BLOOD_SRC="${BLOOD_SRC:-/home/ulezot/Projects/other/blood}"
BLOOD_PKG_ROOT="$BLOOD_SRC/pkg"
BLOOD_CC="${BLOOD_CC:-$HOME/.local/bin/wgpu-cc}"

command -v hyprctl >/dev/null 2>&1 || { echo "skip: hyprctl unavailable" >&2; exit 2; }
command -v wtype >/dev/null 2>&1 || { echo "skip: wtype unavailable" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "skip: python3 unavailable" >&2; exit 2; }
[ -n "${WAYLAND_DISPLAY:-}" ] || { echo "skip: WAYLAND_DISPLAY unset" >&2; exit 2; }

WORK_BASE="${PROCHEIRO_LIVE_TMP:-/tmp/opencode}"
mkdir -p "$WORK_BASE"
WORK=$(mktemp -d "$WORK_BASE/proch19-live.XXXXXX")
RUN="$WORK/run"
PICKER_PID=0
DAEMON_PID=0
cleanup() {
    [ "$PICKER_PID" != 0 ] && kill "$PICKER_PID" 2>/dev/null || true
    [ "$DAEMON_PID" != 0 ] && kill "$DAEMON_PID" 2>/dev/null || true
    [ "$PICKER_PID" != 0 ] && wait "$PICKER_PID" 2>/dev/null || true
    [ "$DAEMON_PID" != 0 ] && wait "$DAEMON_PID" 2>/dev/null || true
    [ -n "$WORK" ] && rm -rf "$WORK"
}
trap cleanup EXIT

mkdir -p "$RUN/procheiro"
chmod 700 "$RUN" "$RUN/procheiro"

if [ -n "${PICKER_BIN:-}" ]; then
    [ -x "$PICKER_BIN" ] || { echo "PICKER_BIN is not executable: $PICKER_BIN" >&2; exit 2; }
    PICKER="$PICKER_BIN"
else
    [ -x "$BLOOD_CC" ] || { echo "skip: missing BLOOD_CC $BLOOD_CC" >&2; exit 2; }
    [ -d "$BLOOD_PKG_ROOT/ui" ] || { echo "skip: BLOOD_SRC=$BLOOD_SRC has no pkg/ui" >&2; exit 2; }
    [ -d "$BLOOD_PKG_ROOT/toml" ] || { echo "skip: BLOOD_SRC=$BLOOD_SRC has no pkg/toml" >&2; exit 2; }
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
    (cd "$WS" && BLOOD_CC="$BLOOD_CC" blood build procheiro-picker -o "$WORK/picker" >/dev/null)
    PICKER="$WORK/picker"
fi

case "$WAYLAND_DISPLAY" in
    /*) WAYLAND_ABS="$WAYLAND_DISPLAY" ;;
    *) WAYLAND_ABS="${XDG_RUNTIME_DIR:-/run/user/1000}/$WAYLAND_DISPLAY" ;;
esac

LOG="$WORK/daemon.log"
python3 "$ROOT/live_fake_daemon.py" "$RUN/procheiro/procheiro.sock" "$LOG" >"$WORK/daemon.out" 2>&1 &
DAEMON_PID=$!
i=0
while [ "$i" -lt 50 ]; do
    [ -S "$RUN/procheiro/procheiro.sock" ] && break
    sleep 0.1
    i=$((i + 1))
done
[ -S "$RUN/procheiro/procheiro.sock" ] || { echo "fake daemon socket missing" >&2; exit 1; }

start_picker() {
    label="$1"
    XDG_RUNTIME_DIR="$RUN" WAYLAND_DISPLAY="$WAYLAND_ABS" PROCHEIRO_PICKER_TRACE=1 \
        "$PICKER" >"$WORK/$label.out" 2>"$WORK/$label.err" &
    PICKER_PID=$!
}

wait_layer() {
    label="$1"
    i=0
    while [ "$i" -lt 60 ]; do
        if hyprctl layers -j 2>/dev/null | grep -q '"namespace": "procheiro"'; then
            return 0
        fi
        kill -0 "$PICKER_PID" 2>/dev/null || return 1
        sleep 0.1
        i=$((i + 1))
    done
    cat "$WORK/$label.err" >&2
    return 1
}

wait_picker_exit() {
    label="$1"
    i=0
    while [ "$i" -lt 60 ]; do
        kill -0 "$PICKER_PID" 2>/dev/null || break
        sleep 0.1
        i=$((i + 1))
    done
    if kill -0 "$PICKER_PID" 2>/dev/null; then
        cat "$WORK/$label.err" >&2
        echo "picker did not close" >&2
        exit 1
    fi
    wait "$PICKER_PID" || true
    PICKER_PID=0
}

assert_layer_gone() {
    if hyprctl layers -j 2>/dev/null | grep -q '"namespace": "procheiro"'; then
        echo "picker layer remained after close" >&2
        exit 1
    fi
}

# Session 1: type a query, refresh on the Changed event, copy selected entry.
start_picker copy
wait_layer copy || { echo "picker layer did not appear" >&2; exit 1; }
sleep 0.4
kill -0 "$PICKER_PID"
hyprctl layers -j | grep -q '"namespace": "procheiro"'

wtype git
i=0
while [ "$i" -lt 50 ]; do
    count=$(grep -c '"query": "git"' "$LOG" 2>/dev/null || true)
    [ "${count:-0}" -ge 1 ] && break
    sleep 0.1
    i=$((i + 1))
done
count=$(grep -c '"query": "git"' "$LOG" 2>/dev/null || true)
[ "${count:-0}" -ge 1 ] || { cat "$LOG" >&2; echo "typed query did not reach search" >&2; exit 1; }

# The fake daemon emits one Changed event after the first git search; the picker must
# refresh with another search while keeping the typed query.
i=0
while [ "$i" -lt 50 ]; do
    count=$(grep -c '"query": "git"' "$LOG" 2>/dev/null || true)
    [ "${count:-0}" -ge 2 ] && break
    sleep 0.1
    i=$((i + 1))
done
count=$(grep -c '"query": "git"' "$LOG" 2>/dev/null || true)
[ "${count:-0}" -ge 2 ] || { cat "$LOG" >&2; echo "Changed event did not refresh search" >&2; exit 1; }

kill -0 "$PICKER_PID"
hyprctl layers -j | grep -q '"namespace": "procheiro"'
wtype -k Return
wait_picker_exit copy

grep -q '"copy": {"id": 1' "$LOG" || { cat "$LOG" >&2; echo "Copy command did not target the selected entry" >&2; exit 1; }
grep -q 'picker: layer_shell=true theme=omarchy' "$WORK/copy.err" || { cat "$WORK/copy.err" >&2; echo "layer-shell or Omarchy theme not active" >&2; exit 1; }
grep -q 'action=copied' "$WORK/copy.err" || { cat "$WORK/copy.err" >&2; echo "picker did not finish copy action" >&2; exit 1; }
assert_layer_gone

# Session 2: move to the image entry and wait for the background decode/upload trace.
start_picker image
wait_layer image || { echo "picker layer did not appear on image session" >&2; exit 1; }
sleep 0.4
wtype -k Down
sleep 0.15
wtype -k Down
i=0
while [ "$i" -lt 60 ]; do
    grep -q 'picker: image ready' "$WORK/image.err" 2>/dev/null && break
    kill -0 "$PICKER_PID" 2>/dev/null || break
    sleep 0.1
    i=$((i + 1))
done
grep -q 'picker: image ready' "$WORK/image.err" || { cat "$WORK/image.err" >&2; cat "$LOG" >&2; echo "image preview was not decoded and uploaded" >&2; exit 1; }
kill -0 "$PICKER_PID"
wtype -k Escape
wait_picker_exit image
grep -q 'image=true' "$WORK/image.err" || { cat "$WORK/image.err" >&2; echo "picker did not retain the uploaded image preview" >&2; exit 1; }
assert_layer_gone

echo "live smoke ok: layer-shell=procheiro overlay, typed query=git, event refresh=2, copy=id 1, image preview uploaded, layers cleaned up"
