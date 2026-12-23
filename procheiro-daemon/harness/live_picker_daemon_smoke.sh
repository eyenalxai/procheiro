#!/bin/sh
# Live Hyprland E2E smoke: the Procheiro picker against the real running daemon.
#
# Seeds a unique text entry and a tiny PNG image through wl-copy, then drives the
# picker with wtype over four sessions:
#   1. search for the image and verify preview fetch + background thumbnail decode
#   2. search for the text payload and copy it with Enter
#   3. search the text entry and pin it with Ctrl+P
#   4. search the pinned text entry and delete it with Delete
# Every session closes with Escape and its layer surface is verified gone.
# Host configuration is snapshotted before/after and must remain unchanged.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
BLOOD_SRC="${BLOOD_SRC:-/home/ulezot/Projects/other/blood}"
BLOOD_PKG_ROOT="$BLOOD_SRC/pkg"
BLOOD_CC="${BLOOD_CC:-$HOME/.local/bin/wgpu-cc}"
DAEMON_BIN="${DAEMON_BIN:-}"
CLIENT_BIN="${CLIENT_BIN:-}"

if [ -z "${WAYLAND_DISPLAY:-}" ] || [ -z "${XDG_RUNTIME_DIR:-}" ]; then
    echo "skip: WAYLAND_DISPLAY/XDG_RUNTIME_DIR is not set" >&2
    exit 0
fi
if ! command -v hyprctl >/dev/null 2>&1 || ! hyprctl version >/dev/null 2>&1; then
    echo "skip: no reachable Hyprland session" >&2
    exit 0
fi
for tool in hyprctl wtype wl-copy wl-paste python3 blood; do
    command -v "$tool" >/dev/null 2>&1 || { echo "skip: $tool unavailable" >&2; exit 2; }
done

WORK_BASE="${PROCHEIRO_LIVE_TMP:-/tmp/opencode}"
mkdir -p "$WORK_BASE"
WORK=$(mktemp -d "$WORK_BASE/proch21-picker-live.XXXXXX")
RUN="$WORK/run"
STATE="$WORK/state"
CONFIG="$WORK/config"
HOME_TMP="$WORK/home"
DAEMON_PID=0
PICKER_PID=0
TOUCHED=0

cleanup() {
    [ "$PICKER_PID" != 0 ] && kill "$PICKER_PID" 2>/dev/null || true
    [ "$DAEMON_PID" != 0 ] && kill "$DAEMON_PID" 2>/dev/null || true
    [ "$PICKER_PID" != 0 ] && wait "$PICKER_PID" 2>/dev/null || true
    [ "$DAEMON_PID" != 0 ] && wait "$DAEMON_PID" 2>/dev/null || true
    if [ "$TOUCHED" = 1 ]; then
        wl-copy --clear >/dev/null 2>&1 || true
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT

if [ -z "$DAEMON_BIN" ]; then
    DAEMON_BIN="$WORK/procheiro-daemon"
    (cd "$ROOT" && blood --db "$WORK/blood-db" build procheiro_daemon.main -o "$DAEMON_BIN" >/dev/null)
fi
if [ -z "$CLIENT_BIN" ]; then
    CLIENT_BIN="$WORK/procheiro-client"
    (cd "$ROOT" && blood --db "$WORK/blood-db" build procheiro_client.main -o "$CLIENT_BIN" >/dev/null)
fi
if [ -n "${PICKER_BIN:-}" ]; then
    PICKER="$PICKER_BIN"
else
    [ -x "$BLOOD_CC" ] || { echo "skip: missing BLOOD_CC $BLOOD_CC" >&2; exit 2; }
    [ -d "$BLOOD_PKG_ROOT/ui" ] || { echo "skip: BLOOD_SRC=$BLOOD_SRC has no pkg/ui" >&2; exit 2; }
    [ -d "$BLOOD_PKG_ROOT/toml" ] || { echo "skip: BLOOD_SRC=$BLOOD_SRC has no pkg/toml" >&2; exit 2; }
    WS="$WORK/ws"
    mkdir -p "$WS/pkg"
    cp -a "$BLOOD_PKG_ROOT/abi" "$BLOOD_PKG_ROOT/ui" "$BLOOD_PKG_ROOT/toml" "$WS/pkg/"
    [ -d "$BLOOD_PKG_ROOT/verify" ] && cp -a "$BLOOD_PKG_ROOT/verify" "$WS/pkg/"
    tar -C "$ROOT" --exclude='.blood' -cf - procheiro-core procheiro-picker package.lock | tar -C "$WS" -xf -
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
    (cd "$WS" && BLOOD_CC="$BLOOD_CC" blood --db "$WORK/blood-db-picker" build procheiro-picker -o "$WORK/picker" >/dev/null)
    PICKER="$WORK/picker"
fi
[ -x "$PICKER" ] || { echo "picker binary is not executable: $PICKER" >&2; exit 2; }

mkdir -p "$RUN" "$STATE" "$CONFIG" "$HOME_TMP"
chmod 700 "$RUN" "$STATE" "$CONFIG" "$HOME_TMP"

case "$WAYLAND_DISPLAY" in
    /*) WAYLAND_ABS="$WAYLAND_DISPLAY" ;;
    *) WAYLAND_ABS="${XDG_RUNTIME_DIR}/$WAYLAND_DISPLAY" ;;
esac

snapshot_host_config() {
    {
        find "$HOME/.config/hypr" "$HOME/.config/omarchy" -type f -printf '%p %s %T@\n' 2>/dev/null || true
    } | sort
}
snapshot_host_config >"$WORK/config.before"

cli() {
    env XDG_RUNTIME_DIR="$RUN" XDG_STATE_HOME="$STATE" XDG_CONFIG_HOME="$CONFIG" HOME="$HOME_TMP" \
        "$CLIENT_BIN" "$@"
}

env XDG_RUNTIME_DIR="$RUN" XDG_STATE_HOME="$STATE" XDG_CONFIG_HOME="$CONFIG" HOME="$HOME_TMP" \
    XDG_CACHE_HOME="$WORK/cache" WAYLAND_DISPLAY="$WAYLAND_ABS" \
    "$DAEMON_BIN" >"$WORK/daemon.out" 2>"$WORK/daemon.err" &
DAEMON_PID=$!
i=0
while [ ! -S "$RUN/procheiro/procheiro.sock" ] && [ "$i" -lt 100 ]; do
    kill -0 "$DAEMON_PID" 2>/dev/null || { cat "$WORK/daemon.err" >&2; echo "daemon exited before socket bind" >&2; exit 1; }
    sleep 0.05
    i=$((i + 1))
done
[ -S "$RUN/procheiro/procheiro.sock" ] || { cat "$WORK/daemon.err" >&2; echo "daemon socket missing" >&2; exit 1; }

TEXT_PAYLOAD="p21picker${RANDOM}$$"
printf '%s' "$TEXT_PAYLOAD" >"$WORK/text.txt"
python3 - "$WORK/tiny.png" <<'PY'
import base64, sys
with open(sys.argv[1], "wb") as f:
    f.write(base64.b64decode(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOoWvT9PwAGwAMTz+NwKgAAAABJRU5ErkJggg=="
    ))
PY

TOUCHED=1
wl-copy --type 'text/plain;charset=utf-8' <"$WORK/text.txt"
sleep 0.5
wl-copy --type 'image/png' <"$WORK/tiny.png"

i=0
while [ "$i" -lt 100 ]; do
    cli status --json >"$WORK/status.json" 2>/dev/null || true
    count=$(python3 - "$WORK/status.json" <<'PY'
import json, sys
try:
    print(json.load(open(sys.argv[1])).get("entries", 0))
except Exception:
    print(0)
PY
)
    [ "${count:-0}" -ge 2 ] && break
    sleep 0.05
    i=$((i + 1))
done
[ "${count:-0}" -ge 2 ] || { cat "$WORK/daemon.err" >&2; echo "daemon did not capture text and image" >&2; exit 1; }

wait_layer() {
    label="$1"
    i=0
    while [ "$i" -lt 80 ]; do
        if hyprctl layers -j 2>/dev/null | grep -q '"namespace": "procheiro"'; then
            return 0
        fi
        kill -0 "$PICKER_PID" 2>/dev/null || { cat "$WORK/$label.err" >&2; return 1; }
        sleep 0.1
        i=$((i + 1))
    done
    cat "$WORK/$label.err" >&2
    return 1
}

wait_picker_exit() {
    label="$1"
    i=0
    while [ "$i" -lt 80 ]; do
        kill -0 "$PICKER_PID" 2>/dev/null || break
        sleep 0.05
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

start_picker() {
    label="$1"
    XDG_RUNTIME_DIR="$RUN" XDG_STATE_HOME="$STATE" WAYLAND_DISPLAY="$WAYLAND_ABS" \
        PROCHEIRO_PICKER_TRACE=1 "$PICKER" >"$WORK/$label.out" 2>"$WORK/$label.err" &
    PICKER_PID=$!
}

wait_for_trace() {
    label="$1"
    needle="$2"
    i=0
    while [ "$i" -lt 80 ]; do
        grep -q "$needle" "$WORK/$label.err" 2>/dev/null && return 0
        kill -0 "$PICKER_PID" 2>/dev/null || break
        sleep 0.05
        i=$((i + 1))
    done
    cat "$WORK/$label.err" >&2
    echo "picker trace missing: $needle" >&2
    return 1
}

# Session 1: find the image, fetch its preview, decode/upload the thumbnail, close.
start_picker preview
wait_layer preview || { echo "picker layer did not appear (preview)" >&2; exit 1; }
sleep 0.4
wtype image
wait_for_trace preview 'picker: image ready'
kill -0 "$PICKER_PID"
grep -q 'picker: layer_shell=true' "$WORK/preview.err" || { cat "$WORK/preview.err" >&2; echo "layer-shell not active" >&2; exit 1; }
wtype -k Escape
sleep 0.1
wtype -k Escape
wait_picker_exit preview
assert_layer_gone

# Session 2: query the unique text payload, copy with Enter, verify clipboard.
start_picker search
wait_layer search || { echo "picker layer did not appear (search)" >&2; exit 1; }
sleep 0.4
wtype "$TEXT_PAYLOAD"
sleep 0.5
wtype -k Return
wait_picker_exit search
assert_layer_gone
grep -q 'action=copied' "$WORK/search.err" || { cat "$WORK/search.err" >&2; echo "picker did not report copy action" >&2; exit 1; }
i=0
COPIED=0
while [ "$i" -lt 60 ]; do
    if wl-paste --no-newline >"$WORK/clipboard.txt" 2>/dev/null && cmp -s "$WORK/text.txt" "$WORK/clipboard.txt"; then
        COPIED=1
        break
    fi
    sleep 0.05
    i=$((i + 1))
done
[ "$COPIED" = 1 ] || { cat "$WORK/daemon.err" >&2; echo "picker copy did not restore the searched payload" >&2; exit 1; }
cli status --json >"$WORK/status.search.json"
python3 - "$WORK/status.search.json" <<'PY'
import json, sys
assert json.load(open(sys.argv[1]))["entries"] >= 2, "history changed after picker copy"
PY

# Session 3: query the text entry and pin it with Ctrl+P.
start_picker pin
wait_layer pin || { echo "picker layer did not appear (pin)" >&2; exit 1; }
sleep 0.4
wtype "$TEXT_PAYLOAD"
sleep 0.5
wtype -M ctrl -k p
sleep 0.5
kill -0 "$PICKER_PID"
cli search "$TEXT_PAYLOAD" --json >"$WORK/pin-search.json"
python3 - "$WORK/pin-search.json" "$TEXT_PAYLOAD" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
entries = data.get("entries", [])
assert entries, "pinned search returned no entries"
assert entries[0]["pinned"] is True, "picker Ctrl+P did not pin the selected entry"
PY
wtype -k Escape
sleep 0.1
wtype -k Escape
wait_picker_exit pin
assert_layer_gone

# Session 4: query the pinned entry and delete it with Delete.
start_picker delete
wait_layer delete || { echo "picker layer did not appear (delete)" >&2; exit 1; }
sleep 0.4
wtype "$TEXT_PAYLOAD"
sleep 0.5
wtype -k Delete
sleep 0.5
kill -0 "$PICKER_PID"
cli search "$TEXT_PAYLOAD" --json >"$WORK/delete-search.json"
python3 - "$WORK/delete-search.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert len(data.get("entries", [])) == 0, "picker Delete did not delete the selected entry"
PY
wtype -k Escape
sleep 0.1
wtype -k Escape
wait_picker_exit delete
assert_layer_gone

# Stop daemon cleanly.
kill -TERM "$DAEMON_PID"
i=0
while kill -0 "$DAEMON_PID" 2>/dev/null && [ "$i" -lt 100 ]; do
    sleep 0.05
    i=$((i + 1))
done
WAIT_RC=0
wait "$DAEMON_PID" || WAIT_RC=$?
DAEMON_PID=0
[ "$WAIT_RC" -eq 0 ] || { cat "$WORK/daemon.err" >&2; echo "daemon exit status $WAIT_RC" >&2; exit 1; }
[ ! -e "$RUN/procheiro/procheiro.sock" ] || { echo "socket remained after shutdown" >&2; exit 1; }
[ ! -e "$RUN/procheiro/procheiro.lock" ] || { echo "lock remained after shutdown" >&2; exit 1; }

snapshot_host_config >"$WORK/config.after"
if ! cmp -s "$WORK/config.before" "$WORK/config.after"; then
    echo "host configuration changed during picker E2E" >&2
    diff -u "$WORK/config.before" "$WORK/config.after" >&2 || true
    exit 1
fi
if [ -s "$WORK/daemon.err" ]; then
    cat "$WORK/daemon.err" >&2
fi

echo "live picker daemon smoke ok: image preview ready, search+copy, Ctrl+P pin, Delete delete, four clean closes, daemon shutdown, host config unchanged"
