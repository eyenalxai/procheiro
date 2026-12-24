#!/bin/sh
# Shim-level harness against a scripted libwayland-server compositor. Covers dynamic
# seat globals, device.finished cleanup, and protocol destructor requests for
# cancelled sources and removed devices on both ext and wlr protocol paths.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/procheiro/harness/live_smoke_common.sh"
TMP="${TMPDIR:-/tmp}/proch16-fake.$$"
RUNTIME="$TMP/runtime"
BIN="${HARNESS_BIN:-${PROCHEIRO_BIN:-}}"
CC="${BLOOD_CC:-clang}"
SRV_PID=""

command -v wayland-scanner >/dev/null 2>&1 || { echo "wayland-scanner is required" >&2; exit 1; }
pkg-config --exists wayland-server 2>/dev/null || { echo "wayland-server headers/libraries are required" >&2; exit 1; }

rm -rf "$TMP"
mkdir -p "$RUNTIME" "$TMP/include"
chmod 700 "$RUNTIME"
printf 'dynamic-seat' > "$TMP/dynamic.expected"
printf 'boundary-seat' > "$TMP/boundary.expected"

mime_of_length() {
    n="$1"
    out="text/plain;x="
    i=${#out}
    while [ "$i" -lt "$n" ]; do
        out="${out}a"
        i=$((i + 1))
    done
    printf '%s' "$out"
}
MIME_256=$(mime_of_length 256)
MIME_257=$(mime_of_length 257)

cleanup() {
    if [ -n "$SRV_PID" ]; then
        kill "$SRV_PID" 2>/dev/null || true
        wait "$SRV_PID" 2>/dev/null || true
    fi
    rm -rf "$TMP"
}
trap cleanup EXIT

if [ -z "$BIN" ]; then
    live_require_build_prerequisites "compositor harness"
    BIN="$TMP/procheiro"
    BLOOD_SRC="$BLOOD_SRC" BLOOD_CC="${BLOOD_CC:-$HOME/.local/bin/wgpu-cc}" \
    PROCHEIRO_BUILD_TMP="${PROCHEIRO_BUILD_TMP:-$TMP}" \
        "$ROOT/procheiro/build.sh" -o "$BIN" >/dev/null
fi
run_harness() {
    PROCHEIRO_HARNESS_MODE=1 "$BIN" "$@"
}

wayland-scanner server-header \
    "$ROOT/procheiro/daemon/protocols/ext-data-control-v1.xml" \
    "$TMP/include/ext-data-control-v1-server-protocol.h"
wayland-scanner server-header \
    "$ROOT/procheiro/daemon/protocols/wlr-data-control-unstable-v1.xml" \
    "$TMP/include/wlr-data-control-unstable-v1-server-protocol.h"
$CC -std=c23 -Wall -Wextra -I"$TMP/include" -I"$ROOT/procheiro/daemon" \
    -o "$TMP/fake_compositor" \
    "$ROOT/procheiro/harness/fake_compositor.c" \
    "$ROOT/procheiro/daemon/ext-data-control-v1-protocol.c" \
    "$ROOT/procheiro/daemon/wlr-data-control-unstable-v1-protocol.c" \
    -lwayland-server

export XDG_RUNTIME_DIR="$RUNTIME"
export WAYLAND_DISPLAY=wayland-1

fail() {
    echo "FAIL: $1" >&2
    for f in "$TMP"/srv.log "$TMP"/client.log; do
        if [ -s "$f" ]; then
            echo "--- $f" >&2
            cat "$f" >&2
        fi
    done
    exit 1
}

start_server() {
    scenario="$1"
    rm -f "$TMP/srv.log" "$TMP/client.log" "$TMP/out.bin"
    "$TMP/fake_compositor" wayland-1 "$scenario" >"$TMP/srv.log" 2>&1 &
    SRV_PID=$!
    i=0
    while [ ! -S "$RUNTIME/wayland-1" ] && [ "$i" -lt 50 ]; do
        sleep 0.05
        i=$((i + 1))
    done
    [ -S "$RUNTIME/wayland-1" ] || fail "fake compositor socket for $scenario"
}

stop_server() {
    if [ -n "$SRV_PID" ]; then
        kill "$SRV_PID" 2>/dev/null || true
        wait "$SRV_PID" 2>/dev/null || true
        SRV_PID=""
    fi
    rm -f "$RUNTIME/wayland-1"
}

for proto in ext wlr; do
    echo "--- dynamic seat ($proto)"
    start_server dynamic
    set +e
    run_harness capture --protocol "$proto" --duration-ms 1500 --max-bytes 4096 --out "$TMP/out.bin" >"$TMP/client.log" 2>&1
    rc=$?
    set -e
    stop_server
    [ "$rc" -eq 0 ] || fail "dynamic seat $proto client exit $rc"
    cmp -s "$TMP/out.bin" "$TMP/dynamic.expected" || fail "dynamic seat $proto payload"
    grep -q "seat_bind seat=1" "$TMP/srv.log" || fail "dynamic seat $proto seat bind"
    grep -q "device_create seat=1 proto=$proto" "$TMP/srv.log" || fail "dynamic seat $proto device create"
    grep -q "selection seat=1 proto=$proto" "$TMP/srv.log" || fail "dynamic seat $proto selection"
    grep -q "offer_receive mime=text/plain;charset=utf-8" "$TMP/srv.log" || fail "dynamic seat $proto receive"

    echo "--- source cancellation destructor ($proto)"
    start_server source-cancel
    set +e
    run_harness restore --protocol "$proto" --mime 'text/plain;charset=utf-8' --text payload --duration-ms 800 >"$TMP/client.log" 2>&1
    rc=$?
    set -e
    stop_server
    [ "$rc" -eq 0 ] || fail "source cancel $proto client exit $rc"
    grep -q "source cancelled source=1" "$TMP/client.log" || fail "source cancel $proto client event"
    grep -q "source_cancelled_sent proto=$proto" "$TMP/srv.log" || fail "source cancel $proto server event"
    grep -q "source_destroy proto=$proto" "$TMP/srv.log" || fail "source cancel $proto protocol destructor"

    echo "--- device finished cleanup ($proto)"
    start_server device-finished
    set +e
    run_harness restore --protocol "$proto" --mime 'text/plain;charset=utf-8' --text payload --duration-ms 900 >"$TMP/client.log" 2>&1
    rc=$?
    set -e
    stop_server
    [ "$rc" -eq 0 ] || fail "device finish $proto client exit $rc"
    grep -q "device_finished_sent seat=0 proto=$proto" "$TMP/srv.log" || fail "device finish $proto server event"
    grep -q "device_destroy seat=0 proto=$proto" "$TMP/srv.log" || fail "device finish $proto device destructor"
    grep -q "source_destroy proto=$proto" "$TMP/srv.log" || fail "device finish $proto source cleanup"

    echo "--- global seat removal cleanup ($proto)"
    start_server global-remove
    set +e
    run_harness restore --protocol "$proto" --mime 'text/plain;charset=utf-8' --text payload --duration-ms 900 >"$TMP/client.log" 2>&1
    rc=$?
    set -e
    stop_server
    [ "$rc" -eq 0 ] || fail "global remove $proto client exit $rc"
    grep -q "global_removed seat=0" "$TMP/srv.log" || fail "global remove $proto server event"
    grep -q "device_destroy seat=0 proto=$proto" "$TMP/srv.log" || fail "global remove $proto device destructor"
    grep -q "source_destroy proto=$proto" "$TMP/srv.log" || fail "global remove $proto source cleanup"

    echo "--- MIME 256-byte capture ($proto)"
    start_server mime-256
    set +e
    run_harness capture --protocol "$proto" --duration-ms 1000 --max-bytes 4096 --capture-mime "$MIME_256" --out "$TMP/out.bin" >"$TMP/client.log" 2>&1
    rc=$?
    set -e
    stop_server
    [ "$rc" -eq 0 ] || fail "MIME 256 $proto client exit $rc"
    cmp -s "$TMP/out.bin" "$TMP/boundary.expected" || fail "MIME 256 $proto payload"
    grep -q "boundary_mime_len=256" "$TMP/srv.log" || fail "MIME 256 $proto server length"
    grep -q "offer_receive mime=$MIME_256" "$TMP/srv.log" || fail "MIME 256 $proto receive"

    echo "--- MIME 257-byte rejection ($proto)"
    rm -f "$TMP/out.bin"
    start_server mime-257
    set +e
    run_harness capture --protocol "$proto" --duration-ms 1000 --max-bytes 4096 --capture-mime "$MIME_257" --out "$TMP/out.bin" >"$TMP/client.log" 2>&1
    rc=$?
    set -e
    stop_server
    [ "$rc" -eq 10 ] || fail "MIME 257 $proto expected skip exit, got $rc"
    [ ! -e "$TMP/out.bin" ] || fail "MIME 257 $proto wrote payload"
    grep -q "SkipReason.EmptyOffer" "$TMP/client.log" || fail "MIME 257 $proto skip reason"
    grep -q "boundary_mime_len=257" "$TMP/srv.log" || fail "MIME 257 $proto server length"
    grep -q "offer_receive" "$TMP/srv.log" && fail "MIME 257 $proto was received"
done

echo "scripted compositor harness passed (dynamic seats, cancellation, device removal, MIME bounds on ext and wlr)"
