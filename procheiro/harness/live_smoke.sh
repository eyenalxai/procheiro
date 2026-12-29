#!/bin/sh
# Live Hyprland layer-shell smoke for the Procheiro picker mode.
#
# Builds the single procheiro binary in a temporary isolated workspace via
# `procheiro-dev build` (BLOOD_SRC and BLOOD_CC from `nix develop`) when PROCHEIRO_BIN is not supplied, opens a fake server socket in a
# temporary runtime directory, launches `procheiro` with no arguments, verifies the layer
# appears, types into the focused search field with wtype, verifies the search
# query and Changed event, presses Enter to copy, then runs a second picker to
# select the image entry and verify background decode/upload, and finally checks
# that each picker exits and removes its layer. Never touches the real clipboard or
# writes host configuration; all sockets, logs, and runtime files stay in WORK.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PROCHEIRO_REPO_ROOT="${PROCHEIRO_REPO_ROOT:-$(CDPATH= cd -- "$ROOT/../.." && pwd)}"
export PROCHEIRO_REPO_ROOT
. "$ROOT/live_smoke_common.sh"
BLOOD_SRC="${BLOOD_SRC:-}"
BLOOD_CC="${BLOOD_CC:-}"

# live_smoke uses procheiro-dev for fake-daemon even when PROCHEIRO_BIN is supplied.
if [ -z "${PROCHEIRO_DEV_BIN:-}" ]; then
    if command -v procheiro-dev >/dev/null 2>&1; then
        PROCHEIRO_DEV_BIN=$(command -v procheiro-dev)
    else
        echo "procheiro-dev unavailable (run inside 'nix develop' or set PROCHEIRO_DEV_BIN)" >&2
        exit 2
    fi
fi
[ -x "$PROCHEIRO_DEV_BIN" ] || {
    echo "PROCHEIRO_DEV_BIN is not executable: $PROCHEIRO_DEV_BIN" >&2
    exit 2
}

command -v hyprctl >/dev/null 2>&1 || { echo "skip: hyprctl unavailable" >&2; exit 2; }
command -v wtype >/dev/null 2>&1 || { echo "skip: wtype unavailable" >&2; exit 2; }
[ -n "${WAYLAND_DISPLAY:-}" ] || { echo "skip: WAYLAND_DISPLAY unset" >&2; exit 2; }

if [ -n "${PROCHEIRO_BIN:-}" ]; then
    [ -x "$PROCHEIRO_BIN" ] || { echo "PROCHEIRO_BIN is not executable: $PROCHEIRO_BIN" >&2; exit 2; }
else
    live_require_build_prerequisites "live smoke"
fi

WORK_BASE="${PROCHEIRO_LIVE_TMP:-${TMPDIR:-/tmp}}"
mkdir -p "$WORK_BASE"
WORK=$(mktemp -d "$WORK_BASE/proch-live.XXXXXX")
RUN="$WORK/run"
PICKER_PID=0
FAKE_PID=0
cleanup() {
    if [ "$PICKER_PID" != 0 ]; then
        kill "$PICKER_PID" 2>/dev/null || true
        wait "$PICKER_PID" 2>/dev/null || true
        PICKER_PID=0
    fi
    if [ "$FAKE_PID" != 0 ]; then
        kill "$FAKE_PID" 2>/dev/null || true
        wait "$FAKE_PID" 2>/dev/null || true
        FAKE_PID=0
    fi
    if [ -n "$WORK" ]; then
        rm -rf "$WORK"
        WORK=""
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

mkdir -p "$RUN/procheiro"
chmod 700 "$RUN" "$RUN/procheiro"

if [ -z "${PROCHEIRO_BIN:-}" ]; then
    PROCHEIRO_BIN="$WORK/procheiro"
    BLOOD_SRC="$BLOOD_SRC" BLOOD_CC="$BLOOD_CC" PROCHEIRO_BUILD_TMP="${PROCHEIRO_BUILD_TMP:-$WORK}" \
        "$PROCHEIRO_DEV_BIN" build -o "$PROCHEIRO_BIN" >/dev/null
fi

case "$WAYLAND_DISPLAY" in
    /*) WAYLAND_ABS="$WAYLAND_DISPLAY" ;;
    *) WAYLAND_ABS="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/$WAYLAND_DISPLAY" ;;
esac

LOG="$WORK/fake.log"
"$PROCHEIRO_DEV_BIN" fake-daemon "$RUN/procheiro/procheiro.sock" "$LOG" >"$WORK/fake.out" 2>&1 &
FAKE_PID=$!
i=0
while [ "$i" -lt 50 ]; do
    [ -S "$RUN/procheiro/procheiro.sock" ] && break
    sleep 0.1
    i=$((i + 1))
done
[ -S "$RUN/procheiro/procheiro.sock" ] || { echo "fake server socket missing" >&2; exit 1; }

start_picker() {
    label="$1"
    XDG_RUNTIME_DIR="$RUN" WAYLAND_DISPLAY="$WAYLAND_ABS" PROCHEIRO_PICKER_TRACE=1 \
        "$PROCHEIRO_BIN" >"$WORK/$label.out" 2>"$WORK/$label.err" &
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
grep -Eq 'picker: layer_shell=true theme=omarchy contrast_ok=true font_set=(geist|builtin) motion=(full|reduced|instant) rendered_pairs=ok logical_w=[1-9][0-9]* logical_h=[1-9][0-9]* physical_w=[1-9][0-9]* physical_h=[1-9][0-9]*' "$WORK/copy.err" || { cat "$WORK/copy.err" >&2; echo "layer-shell, Omarchy theme, contrast, font, motion, or logical/physical size trace not active" >&2; exit 1; }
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
