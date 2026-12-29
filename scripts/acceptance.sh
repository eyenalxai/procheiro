#!/bin/sh
# End-to-end acceptance for Procheiro on a live Hyprland session.
#
# Builds the single procheiro binary in the isolated temporary workspace via
# procheiro-dev build (unless PROCHEIRO_BIN is supplied), then exercises first-use
# auto-start with no pre-started server: `procheiro doctor` starts the background
# server with one `Starting background server...` stderr notice against temporary
# owner-only state/runtime/config directories and reports all checks, while JSON
# status reuse stays silent. Captures unique test entries through the live Wayland
# clipboard, opens the picker layer by launching `procheiro` with no arguments on
# Hyprland, verifies keyboard focus and search by typing the unique payload and
# pressing Enter, checks the restored clipboard contents and intact history, clears
# data and the server-owned live selection, and stops the auto-started server
# cleanly. Host configuration is snapshotted before/after and must stay unchanged;
# the test payload is cleared from the clipboard on exit.
#
# Environment overrides:
#   PROCHEIRO_BIN  prebuilt single binary (skip the build step)
#   BLOOD_SRC, BLOOD_CC  build inputs supplied by `nix develop` (or set explicitly)
#   PROCHEIRO_LIVE_TMP  temp parent dir (default $TMPDIR or /tmp)
#   PROCHEIRO_BUILD_TMP build temp parent (default $TMPDIR or /tmp)
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
. "$ROOT/procheiro/harness/live_smoke_common.sh"

TOOLS="wl-copy wl-paste python3 hyprctl wtype"
# shellcheck disable=SC2086
live_require_prerequisites $TOOLS

# Fail fast on the single binary/build prerequisites (including a supplied
# PROCHEIRO_BIN) before creating temporary work; the isolated builder validates
# the same build paths again.
live_require_build_prerequisites acceptance

live_init_work proch22-acceptance
SERVER_PID=0
SERVER_CHILD=0
PICKER_PID=0
TOUCHED=0

cleanup() {
    live_terminate "$PICKER_PID"
    live_terminate "$SERVER_PID"
    live_cleanup
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

live_build_binaries

# First use with no pre-started server: doctor auto-starts the background server and
# prints exactly one stderr notice while its report goes to stdout.
TOUCHED=1
live_clear_selection
if ! cli doctor >"$WORK/doctor.txt" 2>"$WORK/doctor.err"; then
    cat "$WORK/doctor.txt" >&2
    cat "$WORK/doctor.err" >&2
    echo "first-use doctor failed" >&2
    exit 1
fi
if [ "$(wc -l <"$WORK/doctor.err" | tr -d ' ')" != "1" ] ||
   ! grep -qx 'Starting background server...' "$WORK/doctor.err"; then
    cat "$WORK/doctor.err" >&2
    echo "first-use doctor did not print exactly one startup notice" >&2
    exit 1
fi
i=0
while [ ! -S "$RUN/procheiro/procheiro.sock" ] && [ "$i" -lt 100 ]; do
    sleep 0.05
    i=$((i + 1))
done
[ -S "$RUN/procheiro/procheiro.sock" ] || { echo "doctor auto-start did not create the server socket" >&2; exit 1; }
SERVER_PID=$(live_find_server_pid "$RUN" "$STATE")
[ -n "$SERVER_PID" ] || { echo "auto-started server process not found" >&2; exit 1; }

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
assert_no_inet_sockets "$SERVER_PID" "server"

cli status --json >"$WORK/status.initial.json" 2>"$WORK/status.initial.err"
if [ -s "$WORK/status.initial.err" ]; then
    cat "$WORK/status.initial.err" >&2
    echo "JSON status on an auto-started server printed a human notice" >&2
    exit 1
fi
python3 - "$WORK/status.initial.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["entries"] == 0, "fresh state directory is not empty"
assert data["daemon_version"] == "0.3.0", "unexpected daemon version"
assert data["protocol_version"] == 1, "unexpected protocol version"
PY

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
    live_show_server_err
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
    live_show_server_err
    echo "server did not capture both test entries" >&2
    exit 1
fi
wait_for_search "$DECOY" "$WORK/search-decoy.json" >/dev/null || {
    live_show_server_err
    echo "decoy payload was not searchable through the CLI" >&2
    exit 1
}
TARGET_ID_AGAIN=$(wait_for_search "$TARGET" "$WORK/search-target-again.json") || {
    live_show_server_err
    echo "target payload was not searchable after decoy capture" >&2
    exit 1
}
if [ "$TARGET_ID_AGAIN" != "$TARGET_ID" ]; then
    echo "target entry id changed unexpectedly" >&2
    exit 1
fi

XDG_RUNTIME_DIR="$RUN" XDG_STATE_HOME="$STATE" XDG_CONFIG_HOME="$CONFIG" HOME="$HOME_TMP" \
    XDG_CACHE_HOME="$WORK/cache" WAYLAND_DISPLAY="$WAYLAND_ABS" PROCHEIRO_PICKER_TRACE=1 \
    "$PROCHEIRO_BIN" >"$WORK/picker.out" 2>"$WORK/picker.err" &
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
if ! grep -Eq 'picker: layer_shell=true theme=(fallback|omarchy) contrast_ok=true font_set=(geist|builtin) motion=(full|reduced|instant) rendered_pairs=ok logical_w=[1-9][0-9]* logical_h=[1-9][0-9]* physical_w=[1-9][0-9]* physical_h=[1-9][0-9]*' "$WORK/picker.err"; then
    cat "$WORK/picker.err" >&2
    echo "picker theme/contrast/font/motion/size trace was not valid" >&2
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
    live_show_server_err
    echo "picker copy did not restore the searched target entry" >&2
    exit 1
fi

cli status --json >"$WORK/status.after-copy.json"
python3 - "$WORK/status.after-copy.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["entries"] >= 2, "history was not intact after picker copy"
assert data["daemon_version"] == "0.3.0", "unexpected daemon version"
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
    live_show_server_err
    echo "live selection still present after clear" >&2
    exit 1
fi

live_stop_server
live_assert_host_config_unchanged "acceptance"

echo "acceptance ok: procheiro built, doctor auto-started server with one notice, owner-only temp state/runtime, no INET sockets, picker launched with no args focused search and copied entry id=$TARGET_ID, history intact, clear removed data and selection, graceful shutdown, host config unchanged"
