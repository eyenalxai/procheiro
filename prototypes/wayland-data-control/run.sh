#!/bin/sh
# Throwaway prototype runner: build and exercise capture/restore on a headless Sway.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
TMP="${TMPDIR:-/tmp}/proch6-prototype"
RUNTIME="$TMP/runtime"
BIN="$TMP/wlshim"
DB="$TMP/blood-db"

command -v sway >/dev/null 2>&1 || { echo "sway is required for the headless runner" >&2; exit 1; }
command -v blood >/dev/null 2>&1 || { echo "blood is required" >&2; exit 1; }

rm -rf "$RUNTIME"
mkdir -p "$RUNTIME"
chmod 700 "$RUNTIME"
printf 'output HEADLESS-1 {\n  bg #000000 solid_color\n}\n' > "$TMP/sway.conf"
printf '\211PNG\r\n\032\n\000\000\000\rIHDR\000\000\000\001\000\000\000\001\010\006\000\000\000\037\025\304\211\000\000\000\nIDATx\234c\000\001\000\000\005\000\001\r\n-\264\000\000\000\000IEND\256B`\202' > "$TMP/tiny.png"
printf '0123456789%.0s' 1 2 3 4 5 6 7 8 9 10 > "$TMP/long.txt"

cd "$ROOT"
blood --db "$DB" build prototype.main -o "$BIN"

env XDG_RUNTIME_DIR="$RUNTIME" WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman \
    sway -c "$TMP/sway.conf" >"$TMP/sway.log" 2>&1 &
SWAY_PID=$!
cleanup() {
    kill "$SWAY_PID" 2>/dev/null || true
    wait "$SWAY_PID" 2>/dev/null || true
}
trap cleanup EXIT
sleep 1

export XDG_RUNTIME_DIR="$RUNTIME"
export WAYLAND_DISPLAY=wayland-1

case_run() {
    name="$1"; shift
    proto="$1"; shift
    mime="$1"; shift
    value_flag="$1"; shift
    value="$1"; shift
    echo "--- $name ($proto)"
    "$BIN" restore --protocol "$proto" --mime "$mime" "$value_flag" "$value" --duration-ms 900 >"$TMP/w.log" 2>&1 &
    wpid=$!
    sleep 0.2
    "$BIN" capture --protocol "$proto" --duration-ms 700 --max-bytes 4096 >"$TMP/r.log" 2>&1 || true
    wait "$wpid" || true
    cat "$TMP/r.log"
    if grep -q 'self-echo suppressed' "$TMP/w.log" && grep -q 'served source=.*rc=0' "$TMP/w.log"; then
        echo "writer: self-echo suppressed and served"
    else
        echo "writer: unexpected" >&2
        cat "$TMP/w.log" >&2
        exit 1
    fi
}

case_run text ext 'text/plain;charset=utf-8' --text 'hello from prototype'
case_run url ext 'text/uri-list' --text 'https://example.com/a?b=1'
case_run image ext 'image/png' --file "$TMP/tiny.png"
case_run wlr-text wlr 'text/plain;charset=utf-8' --text 'wlr fallback path'

echo "--- sensitive skip"
"$BIN" restore --mime 'text/plain;charset=utf-8' --text 'secret payload' --sensitive --duration-ms 800 >"$TMP/w.log" 2>&1 &
wpid=$!
sleep 0.2
"$BIN" capture --duration-ms 500 --max-bytes 4096 >"$TMP/r.log" 2>&1 || true
wait "$wpid" || true
cat "$TMP/r.log"
grep -q 'sensitive offer skipped' "$TMP/r.log"

echo "--- cap exceeded"
"$BIN" restore --mime 'text/plain;charset=utf-8' --file "$TMP/long.txt" --duration-ms 800 >"$TMP/w.log" 2>&1 &
wpid=$!
sleep 0.2
"$BIN" capture --duration-ms 400 --max-bytes 32 >"$TMP/r.log" 2>&1 || true
wait "$wpid" || true
cat "$TMP/r.log"
grep -q 'error=cap_exceeded' "$TMP/r.log"

echo "prototype run complete"
