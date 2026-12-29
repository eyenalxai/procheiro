#!/bin/sh
# Read-only live Hyprland smoke: verify the shim reads the current selection without
# writing to the host clipboard or touching host configuration.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/procheiro/harness/live_smoke_common.sh"
WORK_BASE="${PROCHEIRO_LIVE_TMP:-${TMPDIR:-/tmp}}"
TMP="$WORK_BASE/proch16-live.$$"

if [ -z "${WAYLAND_DISPLAY:-}" ] || [ -z "${XDG_RUNTIME_DIR:-}" ]; then
    echo "live smoke skipped: WAYLAND_DISPLAY/XDG_RUNTIME_DIR is not set" >&2
    exit 0
fi
if ! command -v hyprctl >/dev/null 2>&1 || ! hyprctl version >/dev/null 2>&1; then
    echo "live smoke skipped: no reachable Hyprland session" >&2
    exit 0
fi
command -v wl-paste >/dev/null 2>&1 || { echo "live smoke prerequisite missing: wl-paste unavailable" >&2; exit 2; }

if [ -n "${HARNESS_BIN:-}" ]; then
    if [ ! -f "$HARNESS_BIN" ] || [ ! -x "$HARNESS_BIN" ]; then
        echo "live smoke prerequisite missing: HARNESS_BIN is not executable: $HARNESS_BIN" >&2
        exit 2
    fi
elif [ -n "${PROCHEIRO_BIN:-}" ]; then
    if [ ! -f "$PROCHEIRO_BIN" ] || [ ! -x "$PROCHEIRO_BIN" ]; then
        echo "live smoke prerequisite missing: PROCHEIRO_BIN is not executable: $PROCHEIRO_BIN" >&2
        exit 2
    fi
else
    live_require_build_prerequisites "live smoke"
fi

rm -rf "$TMP"
mkdir -p "$TMP"
cleanup() {
    rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

live_build_harness_binary "live smoke" "$TMP/procheiro"

wl-paste --list-types >"$TMP/before.types" 2>/dev/null || true
if [ ! -s "$TMP/before.types" ]; then
    echo "live smoke skipped: host clipboard has no readable selection" >&2
    exit 0
fi
type=""
for candidate in 'text/plain;charset=utf-8' 'text/plain' 'text/uri-list' 'image/png' 'image/jpeg'; do
    if grep -Fxq "$candidate" "$TMP/before.types"; then
        type="$candidate"
        break
    fi
done
if [ -z "$type" ]; then
    echo "live smoke skipped: host selection has no supported MIME offer" >&2
    exit 0
fi
if ! wl-paste --no-newline --type "$type" >"$TMP/before.bin" 2>"$TMP/paste.err"; then
    echo "live smoke skipped: host clipboard is not readable as $type" >&2
    exit 0
fi
before_size=$(wc -c <"$TMP/before.bin" | tr -d ' ')
if [ "$before_size" -eq 0 ]; then
    echo "live smoke skipped: host selection is empty" >&2
    exit 0
fi

set +e
run_harness capture --protocol auto --duration-ms 1500 --max-bytes 4194304 --out "$TMP/captured.bin" >"$TMP/capture.log" 2>&1
crc=$?
set -e
if [ "$crc" -ne 0 ]; then
    echo "live smoke capture failed with exit $crc" >&2
    cat "$TMP/capture.log" >&2
    exit 1
fi
cat "$TMP/capture.log"
grep -q "connected protocol=ext-data-control-v1" "$TMP/capture.log" || {
    echo "live smoke did not prefer ext-data-control-v1" >&2
    exit 1
}
if ! cmp -s "$TMP/before.bin" "$TMP/captured.bin"; then
    echo "live smoke captured bytes differ from the host selection" >&2
    exit 1
fi

if ! wl-paste --no-newline --type "$type" >"$TMP/after.bin" 2>"$TMP/paste.err"; then
    echo "live smoke could not re-read the host selection" >&2
    exit 1
fi
wl-paste --list-types >"$TMP/after.types" 2>/dev/null || true
if ! cmp -s "$TMP/before.bin" "$TMP/after.bin"; then
    echo "live smoke changed the host clipboard content" >&2
    exit 1
fi
if ! cmp -s "$TMP/before.types" "$TMP/after.types"; then
    echo "live smoke changed the host clipboard offer types" >&2
    exit 1
fi
echo "live Hyprland smoke passed: read $before_size bytes ($type) without writing the selection"
