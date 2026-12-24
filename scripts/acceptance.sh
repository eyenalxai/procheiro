#!/bin/sh
# End-to-end acceptance for Procheiro on a live Hyprland session.
#
# Builds the daemon and client from the root workspace, builds the picker in the
# isolated temporary workspace via procheiro-picker/build.sh (unless overrides are
# supplied), starts the daemon against temporary owner-only state/runtime/config
# directories, runs doctor, captures a unique test entry through the live Wayland
# clipboard, opens the picker layer on Hyprland, verifies keyboard focus and search
# by typing the unique payload and pressing Enter, checks the restored clipboard
# contents and intact history, clears data and the daemon-owned live selection,
# and stops the daemon cleanly. Host configuration is snapshotted before/after and
# must stay unchanged; the test payload is cleared from the clipboard on exit.
#
# Environment overrides:
#   DAEMON_BIN, CLIENT_BIN, PICKER_BIN  prebuilt binaries (skip that build step)
#   BLOOD_SRC                           local Blood checkout (default /home/ulezot/Projects/other/blood)
#   BLOOD_CC                            compiler wrapper (default $HOME/.local/bin/wgpu-cc)
#   PROCHEIRO_LIVE_TMP                  temp parent dir (default /tmp/opencode)
#   PROCHEIRO_BUILD_TMP                 picker build temp parent (default /tmp/opencode)
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
. "$ROOT/procheiro-daemon/harness/live_smoke_common.sh"
BLOOD_SRC="${BLOOD_SRC:-/home/ulezot/Projects/other/blood}"
BLOOD_CC="${BLOOD_CC:-$HOME/.local/bin/wgpu-cc}"
DAEMON_BIN="${DAEMON_BIN:-}"
CLIENT_BIN="${CLIENT_BIN:-}"
PICKER_BIN="${PICKER_BIN:-}"

TOOLS="wl-copy wl-paste python3 hyprctl wtype"
if [ -z "$DAEMON_BIN" ] || [ -z "$CLIENT_BIN" ] || [ -z "$PICKER_BIN" ]; then
    TOOLS="$TOOLS blood"
fi
# shellcheck disable=SC2086
live_require_prerequisites $TOOLS

# Fail fast on picker build prerequisites before creating temporary work; the
# isolated picker builder validates the same paths again.
if [ -z "$PICKER_BIN" ]; then
    [ -x "$BLOOD_CC" ] || { echo "acceptance prerequisite missing: BLOOD_CC wrapper $BLOOD_CC" >&2; exit 2; }
    [ -d "$BLOOD_SRC/pkg/ui" ] || { echo "acceptance prerequisite missing: BLOOD_SRC=$BLOOD_SRC has no pkg/ui" >&2; exit 2; }
    [ -d "$BLOOD_SRC/pkg/toml" ] || { echo "acceptance prerequisite missing: BLOOD_SRC=$BLOOD_SRC has no pkg/toml" >&2; exit 2; }
    [ -d "$BLOOD_SRC/pkg/abi" ] || { echo "acceptance prerequisite missing: BLOOD_SRC=$BLOOD_SRC has no pkg/abi" >&2; exit 2; }
fi

live_init_work proch22-acceptance
DAEMON_PID=0
PICKER_PID=0
TOUCHED=0

cleanup() {
    live_terminate "$PICKER_PID"
    live_terminate "$DAEMON_PID"
    live_cleanup
}
trap cleanup EXIT

live_build_binaries
if [ -n "$PICKER_BIN" ]; then
    [ -x "$PICKER_BIN" ] || { echo "picker binary is not executable: $PICKER_BIN" >&2; exit 2; }
    PICKER="$PICKER_BIN"
else
    PICKER="$WORK/procheiro-picker"
    BLOOD_SRC="$BLOOD_SRC" BLOOD_CC="$BLOOD_CC" PROCHEIRO_BUILD_TMP="${PROCHEIRO_BUILD_TMP:-$WORK}" \
        "$ROOT/procheiro-picker/build.sh" -o "$PICKER" >/dev/null
fi
[ -x "$PICKER" ] || { echo "picker binary is not executable: $PICKER" >&2; exit 2; }

live_start_daemon

check_mode() {
    path="$1"
    expected="$2"
    label="$3"
    actual=$(stat -c '%a' "$path" 2>/dev/null || true)
    if [ "$actual" != "$expected" ]; then
        echo "$label permissions are ${actual:-missing}, expected $expected ($path)" >&2
        exit 1
    fi
}
check_mode "$RUN/procheiro" 700 "runtime directory"
check_mode "$STATE/procheiro" 700 "state directory"
check_mode "$STATE/procheiro/history.db" 600 "history database"

assert_no_inet_sockets() {
    pid="$1"
    label="$2"
    if ! python3 - "$pid" "$label" <<'PY'
import os, sys
pid = sys.argv[1]
label = sys.argv[2]
try:
    entries = os.listdir(f"/proc/{pid}/fd")
except OSError as exc:
    sys.exit(f"cannot inspect {label} fds: {exc}")
inodes = set()
for entry in entries:
    try:
        target = os.readlink(f"/proc/{pid}/fd/{entry}")
    except OSError:
        continue
    if target.startswith("socket:[") and target.endswith("]"):
        inodes.add(target[8:-1])
inet = set()
for table in ("tcp", "tcp6", "udp", "udp6", "raw", "raw6"):
    try:
        lines = open(f"/proc/{pid}/net/{table}").read().splitlines()[1:]
    except OSError:
        continue
    for line in lines:
        parts = line.split()
        if len(parts) >= 10:
            inet.add(parts[9])
overlap = inodes & inet
if overlap:
    sys.exit(f"{label} has INET socket inodes: {sorted(overlap)}")
PY
    then
        echo "$label opened an INET socket" >&2
        exit 1
    fi
}
assert_no_inet_sockets "$DAEMON_PID" "daemon"

cli status --json >"$WORK/status.initial.json"
python3 - "$WORK/status.initial.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["entries"] == 0, "fresh state directory is not empty"
assert data["daemon_version"] == "0.1.0", "unexpected daemon version"
assert data["protocol_version"] == 1, "unexpected protocol version"
PY

if ! cli doctor >"$WORK/doctor.txt"; then
    cat "$WORK/doctor.txt" >&2
    echo "doctor failed" >&2
    exit 1
fi
for needle in \
    'PASS socket:' \
    'PASS daemon_version:' \
    'PASS state_dir_permissions:' \
    'PASS database:' \
    'PASS wayland:' \
    'doctor: all checks passed'
do
    if ! grep -q "$needle" "$WORK/doctor.txt"; then
        cat "$WORK/doctor.txt" >&2
        echo "doctor output missing: $needle" >&2
        exit 1
    fi
done

NONCE=$(live_nonce)
TARGET="proch22accept${NONCE}"
DECOY="proch22decoy${NONCE}"
printf '%s' "$TARGET" >"$WORK/target.txt"
printf '%s' "$DECOY" >"$WORK/decoy.txt"

wait_for_search() {
    needle="$1"
    out="$2"
    i=0
    while [ "$i" -lt 120 ]; do
        cli search "$needle" --json >"$out" 2>/dev/null || true
        found_id=$(python3 - "$out" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
    entries = data.get("entries", [])
    if entries:
        print(entries[0]["id"])
except Exception:
    pass
PY
)
        if [ -n "$found_id" ]; then
            printf '%s\n' "$found_id"
            return 0
        fi
        sleep 0.05
        i=$((i + 1))
    done
    return 1
}

TOUCHED=1
wl-copy --type 'text/plain;charset=utf-8' <"$WORK/target.txt"
TARGET_ID=$(wait_for_search "$TARGET" "$WORK/search-target.json") || {
    cat "$WORK/daemon.err" >&2
    echo "target payload was not captured and searchable through the CLI" >&2
    exit 1
}

# Copy the decoy after the target so the newest-first list selection starts on the
# decoy; the picker must search and copy the target instead.
wl-copy --type 'text/plain;charset=utf-8' <"$WORK/decoy.txt"
i=0
count=0
while [ "$i" -lt 120 ]; do
    cli status --json >"$WORK/status.two.json" 2>/dev/null || true
    count=$(python3 - "$WORK/status.two.json" <<'PY'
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
if [ "${count:-0}" -lt 2 ]; then
    cat "$WORK/daemon.err" >&2
    echo "daemon did not capture both test entries" >&2
    exit 1
fi
wait_for_search "$DECOY" "$WORK/search-decoy.json" >/dev/null || {
    cat "$WORK/daemon.err" >&2
    echo "decoy payload was not searchable through the CLI" >&2
    exit 1
}
TARGET_ID_AGAIN=$(wait_for_search "$TARGET" "$WORK/search-target-again.json") || {
    cat "$WORK/daemon.err" >&2
    echo "target payload was not searchable after decoy capture" >&2
    exit 1
}
if [ "$TARGET_ID_AGAIN" != "$TARGET_ID" ]; then
    echo "target entry id changed unexpectedly" >&2
    exit 1
fi

XDG_RUNTIME_DIR="$RUN" XDG_STATE_HOME="$STATE" XDG_CONFIG_HOME="$CONFIG" HOME="$HOME_TMP" \
    XDG_CACHE_HOME="$WORK/cache" WAYLAND_DISPLAY="$WAYLAND_ABS" PROCHEIRO_PICKER_TRACE=1 \
    "$PICKER" >"$WORK/picker.out" 2>"$WORK/picker.err" &
PICKER_PID=$!

wait_layer() {
    i=0
    while [ "$i" -lt 80 ]; do
        if hyprctl layers -j 2>/dev/null | grep -q '"namespace": "procheiro"'; then
            return 0
        fi
        if ! kill -0 "$PICKER_PID" 2>/dev/null; then
            cat "$WORK/picker.err" >&2
            return 1
        fi
        sleep 0.1
        i=$((i + 1))
    done
    cat "$WORK/picker.err" >&2
    return 1
}

wait_trace() {
    needle="$1"
    i=0
    while [ "$i" -lt 80 ]; do
        if grep -q "$needle" "$WORK/picker.err" 2>/dev/null; then
            return 0
        fi
        if ! kill -0 "$PICKER_PID" 2>/dev/null; then
            break
        fi
        sleep 0.05
        i=$((i + 1))
    done
    cat "$WORK/picker.err" >&2
    echo "picker trace missing: $needle" >&2
    return 1
}

wait_picker_exit() {
    i=0
    while [ "$i" -lt 80 ]; do
        kill -0 "$PICKER_PID" 2>/dev/null || break
        sleep 0.05
        i=$((i + 1))
    done
    if kill -0 "$PICKER_PID" 2>/dev/null; then
        cat "$WORK/picker.err" >&2
        echo "picker did not close after Return" >&2
        exit 1
    fi
    wait "$PICKER_PID" || true
    PICKER_PID=0
}

wait_layer || { echo "picker layer did not appear on Hyprland" >&2; exit 1; }
wait_trace 'picker: layer_shell=true' || { echo "picker did not use layer-shell" >&2; exit 1; }
if ! grep -Eq 'picker: layer_shell=true theme=(fallback|omarchy) contrast_ok=true' "$WORK/picker.err"; then
    cat "$WORK/picker.err" >&2
    echo "picker theme/contrast trace was not valid" >&2
    exit 1
fi
assert_no_inet_sockets "$PICKER_PID" "picker"

sleep 0.4
wtype "$TARGET"
sleep 0.5
wtype -k Return
wait_picker_exit

if hyprctl layers -j 2>/dev/null | grep -q '"namespace": "procheiro"'; then
    echo "picker layer remained after close" >&2
    exit 1
fi
if ! grep -Eq 'picker: keys=[1-9][0-9]* edits=[1-9][0-9]* action=copied entries=[1-9][0-9]* missing=false' "$WORK/picker.err"; then
    cat "$WORK/picker.err" >&2
    echo "picker did not report focused search and copy action" >&2
    exit 1
fi

i=0
copied=0
while [ "$i" -lt 80 ]; do
    if wl-paste --no-newline >"$WORK/clipboard.txt" 2>/dev/null && cmp -s "$WORK/target.txt" "$WORK/clipboard.txt"; then
        copied=1
        break
    fi
    sleep 0.05
    i=$((i + 1))
done
if [ "$copied" != 1 ]; then
    cat "$WORK/daemon.err" >&2
    echo "picker copy did not restore the searched target entry" >&2
    exit 1
fi

cli status --json >"$WORK/status.after-copy.json"
python3 - "$WORK/status.after-copy.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["entries"] >= 2, "history was not intact after picker copy"
assert data["daemon_version"] == "0.1.0", "unexpected daemon version"
assert data["protocol_version"] == 1, "unexpected protocol version"
PY

cli clear --json >"$WORK/clear.json"
python3 - "$WORK/clear.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["entries_remaining"] == 0, "entries remain after clear"
assert data["bytes_remaining"] == 0, "bytes remain after clear"
assert data["selection_cleared"] is True, "daemon-owned live selection was not cleared"
PY
i=0
cleared=0
while [ "$i" -lt 40 ]; do
    if ! wl-paste --list-types >"$WORK/types.after-clear.txt" 2>&1; then
        cleared=1
        break
    fi
    if grep -q 'Nothing is copied' "$WORK/types.after-clear.txt" 2>/dev/null; then
        cleared=1
        break
    fi
    sleep 0.05
    i=$((i + 1))
done
if [ "$cleared" != 1 ]; then
    cat "$WORK/types.after-clear.txt" >&2
    cat "$WORK/daemon.err" >&2
    echo "live selection still present after clear" >&2
    exit 1
fi

live_stop_daemon
live_assert_host_config_unchanged "acceptance"

echo "acceptance ok: daemon/client/picker built, doctor passed, owner-only temp state/runtime, picker layer focus+search copied entry id=$TARGET_ID, history intact, clear removed data and selection, graceful shutdown, host config unchanged"
