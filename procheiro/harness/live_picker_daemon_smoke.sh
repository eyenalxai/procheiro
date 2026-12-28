#!/bin/sh
# Live Hyprland E2E smoke: the Procheiro picker (launched as `procheiro` with no
# arguments) auto-starts the real background server (`procheiro serve`) on first use
# without printing a CLI startup notice, then survives the picker closing. A second
# isolated launch proves startup failure still opens the picker with an unavailable
# status and bounded reason.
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
. "$ROOT/procheiro/harness/live_smoke_common.sh"
PROCHEIRO_BIN="${PROCHEIRO_BIN:-}"

live_require_prerequisites hyprctl wtype wl-copy wl-paste python3
live_require_build_prerequisites

live_init_work proch21-picker-live
SERVER_PID=0
SERVER_CHILD=0
PICKER_PID=0
FAIL_PICKER_PID=0
TOUCHED=0

cleanup() {
    live_terminate "$PICKER_PID"
    live_terminate "$FAIL_PICKER_PID"
    live_terminate "$SERVER_PID"
    live_cleanup
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

live_build_binaries
TOUCHED=1
live_clear_selection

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
    XDG_RUNTIME_DIR="$RUN" XDG_STATE_HOME="$STATE" XDG_CONFIG_HOME="$CONFIG" \
        HOME="$HOME_TMP" XDG_CACHE_HOME="$WORK/cache" WAYLAND_DISPLAY="$WAYLAND_ABS" \
        PROCHEIRO_PICKER_TRACE=1 "$PROCHEIRO_BIN" >"$WORK/$label.out" 2>"$WORK/$label.err" &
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

# Bootstrap: launch the picker with no pre-started server. It must auto-start
# `procheiro serve` silently (no human notice), open its layer, close cleanly, and
# leave the auto-started server running for the sessions below.
start_picker bootstrap
wait_layer bootstrap || { echo "picker layer did not appear (bootstrap)" >&2; exit 1; }
i=0
while [ ! -S "$RUN/procheiro/procheiro.sock" ] && [ "$i" -lt 100 ]; do
    sleep 0.05
    i=$((i + 1))
done
[ -S "$RUN/procheiro/procheiro.sock" ] || { cat "$WORK/bootstrap.err" >&2; echo "picker auto-start did not create the server socket" >&2; exit 1; }
SERVER_PID=$(live_find_server_pid "$RUN" "$STATE")
[ -n "$SERVER_PID" ] || { echo "picker auto-start server process not found" >&2; exit 1; }
[ "$(stat -c '%a' "$RUN/procheiro/procheiro.sock" 2>/dev/null || true)" = "600" ] || { echo "picker auto-started socket is not 0600" >&2; exit 1; }
if grep -q 'Starting background server...' "$WORK/bootstrap.err"; then
    cat "$WORK/bootstrap.err" >&2
    echo "picker printed a CLI startup notice" >&2
    exit 1
fi
sleep 0.2
wtype -k Escape
wait_picker_exit bootstrap
assert_layer_gone
kill -0 "$SERVER_PID" 2>/dev/null || { echo "auto-started server exited with the picker" >&2; exit 1; }

# Seed unique text and image payloads through wl-copy for the picker sessions.
TEXT_PAYLOAD="p21picker$(live_nonce)"
printf '%s' "$TEXT_PAYLOAD" >"$WORK/text.txt"
python3 - "$WORK/tiny.png" <<'PY'
import base64, sys
with open(sys.argv[1], "wb") as f:
    f.write(base64.b64decode(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOoWvT9PwAGwAMTz+NwKgAAAABJRU5ErkJggg=="
    ))
PY
wl-copy --type 'text/plain;charset=utf-8' <"$WORK/text.txt"
sleep 0.5
wl-copy --type 'image/png' <"$WORK/tiny.png"
i=0
count=0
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
[ "${count:-0}" -ge 2 ] || { echo "auto-started server did not capture text and image" >&2; exit 1; }

# Session 1: find the image, fetch its preview, decode/upload the thumbnail, close.
start_picker preview
wait_layer preview || { echo "picker layer did not appear (preview)" >&2; exit 1; }
sleep 0.4
wtype image
wait_for_trace preview 'picker: image ready'
kill -0 "$PICKER_PID"
grep -Eq 'picker: layer_shell=true theme=(fallback|omarchy) contrast_ok=true font_set=(geist|builtin) motion=(full|reduced|instant) rendered_pairs=ok logical_w=[1-9][0-9]* logical_h=[1-9][0-9]* physical_w=[1-9][0-9]* physical_h=[1-9][0-9]*' "$WORK/preview.err" || { cat "$WORK/preview.err" >&2; echo "layer-shell, theme, contrast, font, motion, or logical/physical size trace not active" >&2; exit 1; }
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
[ "$COPIED" = 1 ] || { live_show_server_err; echo "picker copy did not restore the searched payload" >&2; exit 1; }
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

# Stop the server cleanly.
live_stop_server

# Startup failure: a blocked state path makes the auto-started server exit early;
# the picker must still open with an unavailable status and bounded reason, print no
# CLI startup notice, and close cleanly without hanging.
FAIL_RUN="$WORK/fail/run"
FAIL_STATE="$WORK/fail/state"
FAIL_CONFIG="$WORK/fail/config"
FAIL_HOME="$WORK/fail/home"
FAIL_CACHE="$WORK/fail/cache"
mkdir -p "$FAIL_RUN" "$FAIL_STATE" "$FAIL_CONFIG" "$FAIL_HOME" "$FAIL_CACHE"
chmod 700 "$FAIL_RUN" "$FAIL_STATE" "$FAIL_CONFIG" "$FAIL_HOME" "$FAIL_CACHE"
printf 'not a directory' >"$FAIL_STATE/procheiro"
chmod 200 "$FAIL_STATE/procheiro"
XDG_RUNTIME_DIR="$FAIL_RUN" XDG_STATE_HOME="$FAIL_STATE" XDG_CONFIG_HOME="$FAIL_CONFIG" \
    HOME="$FAIL_HOME" XDG_CACHE_HOME="$FAIL_CACHE" WAYLAND_DISPLAY="$WAYLAND_ABS" \
    PROCHEIRO_PICKER_TRACE=1 "$PROCHEIRO_BIN" >"$WORK/fail.out" 2>"$WORK/fail.err" &
PICKER_PID=$!
wait_layer fail || { echo "picker layer did not appear on startup failure" >&2; exit 1; }
i=0
while [ "$i" -lt 80 ]; do
    grep -q 'picker: daemon unavailable reason=' "$WORK/fail.err" 2>/dev/null && break
    sleep 0.05
    i=$((i + 1))
done
grep -q 'picker: daemon unavailable reason=background server failed to start:' "$WORK/fail.err" || {
    cat "$WORK/fail.err" >&2
    echo "picker did not surface the startup failure reason" >&2
    exit 1
}
grep -q 'state directory is unavailable' "$WORK/fail.err" || {
    cat "$WORK/fail.err" >&2
    echo "picker startup failure reason missing server detail" >&2
    exit 1
}
if grep -q 'Starting background server...' "$WORK/fail.err"; then
    cat "$WORK/fail.err" >&2
    echo "picker startup failure printed a CLI startup notice" >&2
    exit 1
fi
sleep 0.2
wtype -k Escape
wait_picker_exit fail
assert_layer_gone
[ -z "$(live_server_pids "$FAIL_RUN" "$FAIL_STATE")" ] || { echo "picker failure left a server process" >&2; exit 1; }

live_assert_host_config_unchanged "picker E2E"

echo "live picker server smoke ok: picker auto-started server without notice and server persisted, image preview ready, search+copy, Ctrl+P pin, Delete delete, four clean closes, startup failure opened unavailable status with bounded reason, server shutdown, host config unchanged"
