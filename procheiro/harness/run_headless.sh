#!/bin/sh
# Isolated headless compositor harness for the Wayland data-control shim and state machine.
# Runs all scenarios in a private XDG_RUNTIME_DIR against a headless Sway compositor;
# the host session, clipboard, and configuration are untouched.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/procheiro/harness/live_smoke_common.sh"
BIN="${HARNESS_BIN:-${PROCHEIRO_BIN:-}}"
TMP="${TMPDIR:-/tmp}/proch16-headless.$$"
RUNTIME="$TMP/runtime"

command -v sway >/dev/null 2>&1 || { echo "sway is required for the headless harness" >&2; exit 1; }
command -v wl-paste >/dev/null 2>&1 || { echo "wl-paste is required for the headless harness" >&2; exit 1; }

rm -rf "$TMP"
mkdir -p "$RUNTIME"
chmod 700 "$RUNTIME"
printf 'output HEADLESS-1 {\n  bg #000000 solid_color\n}\n' > "$TMP/sway.conf"
printf '\211PNG\r\n\032\n\000\000\000\rIHDR\000\000\000\001\000\000\000\001\010\006\000\000\000\037\025\304\211\000\000\000\nIDATx\234c\000\001\000\000\005\000\001\r\n-\264\000\000\000\000IEND\256B`\202' > "$TMP/tiny.png"
printf 'hello from procheiro' > "$TMP/text.txt"
printf 'https://example.com/a?b=1' > "$TMP/url.txt"
printf 'sidecar' > "$TMP/sidecar.txt"
printf '0123456789%.0s' 1 2 3 4 5 6 7 8 9 10 > "$TMP/long.txt"

if [ -z "$BIN" ]; then
  live_require_build_prerequisites "headless harness"
  BIN="$TMP/procheiro"
  BLOOD_SRC="$BLOOD_SRC" BLOOD_CC="${BLOOD_CC:-$HOME/.local/bin/wgpu-cc}" \
  PROCHEIRO_BUILD_TMP="${PROCHEIRO_BUILD_TMP:-$TMP}" \
    "$ROOT/procheiro/build.sh" -o "$BIN" >/dev/null
fi
run_harness() {
    PROCHEIRO_HARNESS_MODE=1 "$BIN" "$@"
}

env XDG_RUNTIME_DIR="$RUNTIME" WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman \
    sway -c "$TMP/sway.conf" >"$TMP/sway.log" 2>&1 &
SWAY_PID=$!
cleanup() {
    kill "$SWAY_PID" 2>/dev/null || true
    wait "$SWAY_PID" 2>/dev/null || true
    rm -rf "$TMP"
}
trap cleanup EXIT

i=0
while [ ! -S "$RUNTIME/wayland-1" ] && [ "$i" -lt 50 ]; do
    sleep 0.1
    i=$((i + 1))
done
if [ ! -S "$RUNTIME/wayland-1" ]; then
    echo "headless sway did not create wayland-1" >&2
    cat "$TMP/sway.log" >&2 || true
    exit 1
fi
export XDG_RUNTIME_DIR="$RUNTIME"
export WAYLAND_DISPLAY=wayland-1

fail() {
    echo "FAIL: $1" >&2
    for f in sway.log w.log w1.log w2.log r.log paste.err; do
        if [ -s "$TMP/$f" ]; then
            echo "--- $f" >&2
            cat "$TMP/$f" >&2
        fi
    done
    exit 1
}

run_case() {
    name="$1"
    proto="$2"
    expected_proto="$3"
    mime="$4"
    flag="$5"
    value="$6"
    expected_file="$7"

    echo "--- $name protocol=$proto mime=$mime"
    rm -f "$TMP/out.bin" "$TMP/pasted.bin" "$TMP/w.log" "$TMP/r.log"
    run_harness restore --protocol "$proto" --mime "$mime" "$flag" "$value" --duration-ms 1600 >"$TMP/w.log" 2>&1 &
    wpid=$!
    sleep 0.3
    set +e
    run_harness capture --protocol "$proto" --duration-ms 1200 --max-bytes 1048576 --out "$TMP/out.bin" >"$TMP/r.log" 2>&1
    rrc=$?
    wl-paste --no-newline --type "$mime" >"$TMP/pasted.bin" 2>"$TMP/paste.err"
    prc=$?
    set -e
    wrc=0
    wait "$wpid" || wrc=$?

    grep -q "connected protocol=$expected_proto" "$TMP/w.log" || fail "$name writer protocol"
    grep -q "connected protocol=$expected_proto" "$TMP/r.log" || fail "$name reader protocol"
    [ "$rrc" -eq 0 ] || fail "$name capture exit $rrc"
    grep -q "captured mime=$mime" "$TMP/r.log" || fail "$name captured mime"
    cmp -s "$TMP/out.bin" "$expected_file" || fail "$name captured bytes differ"
    [ "$prc" -eq 0 ] || fail "$name wl-paste exit $prc"
    cmp -s "$TMP/pasted.bin" "$expected_file" || fail "$name wl-paste bytes differ"
    grep -q "self-echo suppressed" "$TMP/w.log" || fail "$name self-echo suppression"
    grep -q "served source=" "$TMP/w.log" || fail "$name async send service"
    [ "$wrc" -eq 0 ] || fail "$name restore exit $wrc"
}

run_case "text" auto ext-data-control-v1 'text/plain;charset=utf-8' --text 'hello from procheiro' "$TMP/text.txt"
run_case "url-list" auto ext-data-control-v1 'text/uri-list' --text 'https://example.com/a?b=1' "$TMP/url.txt"
run_case "image" auto ext-data-control-v1 'image/png' --file "$TMP/tiny.png" "$TMP/tiny.png"
run_case "wlr-text" wlr wlr-data-control-unstable-v1 'text/plain;charset=utf-8' --text 'hello from procheiro' "$TMP/text.txt"
run_case "wlr-url-list" wlr wlr-data-control-unstable-v1 'text/uri-list' --text 'https://example.com/a?b=1' "$TMP/url.txt"
run_case "wlr-image" wlr wlr-data-control-unstable-v1 'image/png' --file "$TMP/tiny.png" "$TMP/tiny.png"

echo "--- blocked MIME skip (caller-supplied blocked MIME)"
rm -f "$TMP/out.bin"
run_harness restore --protocol auto --mime 'text/plain;charset=utf-8' --text 'blocked payload' \
    --extra-mime 'application/x-procheiro-blocked' --extra-file "$TMP/sidecar.txt" \
    --duration-ms 900 >"$TMP/w.log" 2>&1 &
wpid=$!
sleep 0.3
set +e
run_harness capture --protocol auto --duration-ms 700 --max-bytes 4096 \
    --block 'application/x-procheiro-blocked' --out "$TMP/out.bin" >"$TMP/r.log" 2>&1
rrc=$?
set -e
wrc=0
wait "$wpid" || wrc=$?
[ "$rrc" -eq 10 ] || fail "blocked MIME skip expected skip exit, got $rrc"
[ ! -e "$TMP/out.bin" ] || fail "blocked MIME skip wrote payload"
grep -q "capture skipped reason=SkipReason.BlockedMime" "$TMP/r.log" || fail "blocked MIME skip reason"
grep -q "served source=" "$TMP/w.log" && fail "blocked MIME skip read payload"
grep -q "self-echo suppressed" "$TMP/w.log" || fail "blocked MIME skip self-echo"
[ "$wrc" -eq 0 ] || fail "blocked MIME skip writer exit $wrc"

echo "--- source cancellation"
run_harness restore --protocol auto --mime 'text/plain;charset=utf-8' --text 'first source' \
    --duration-ms 1600 >"$TMP/w1.log" 2>&1 &
w1pid=$!
sleep 0.3
run_harness restore --protocol auto --mime 'text/plain;charset=utf-8' --text 'second source' \
    --duration-ms 700 >"$TMP/w2.log" 2>&1 &
w2pid=$!
w1rc=0
w2rc=0
wait "$w2pid" || w2rc=$?
wait "$w1pid" || w1rc=$?
[ "$w2rc" -eq 0 ] || fail "cancellation second writer exit $w2rc"
[ "$w1rc" -eq 0 ] || fail "cancellation first writer exit $w1rc"
grep -q "source cancelled source=" "$TMP/w1.log" || fail "cancellation event missing"
grep -q "restore summary self_echo=1 served=0 cancelled=1 failed=0" "$TMP/w1.log" || fail "cancellation summary mismatch"
grep -q "self-echo suppressed" "$TMP/w2.log" || fail "cancellation second self-echo"

echo "--- capture bound"
rm -f "$TMP/out.bin"
run_harness restore --protocol auto --mime 'text/plain;charset=utf-8' --file "$TMP/long.txt" --duration-ms 1000 >"$TMP/w.log" 2>&1 &
wpid=$!
sleep 0.3
set +e
run_harness capture --protocol auto --duration-ms 800 --max-bytes 32 --out "$TMP/out.bin" >"$TMP/r.log" 2>&1
rrc=$?
set -e
wrc=0
wait "$wpid" || wrc=$?
[ "$rrc" -eq 1 ] || fail "capture bound expected failure exit, got $rrc"
[ ! -e "$TMP/out.bin" ] || fail "capture bound wrote payload"
grep -q "CaptureError.CapExceeded" "$TMP/r.log" || fail "capture bound reason"
[ "$wrc" -eq 0 ] || fail "capture bound writer exit $wrc"

echo "headless Wayland harness passed (ext and wlr protocol paths)"
