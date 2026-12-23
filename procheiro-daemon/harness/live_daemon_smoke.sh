#!/bin/sh
# Live Hyprland smoke for the Procheiro daemon.
#
# Starts the daemon against temporary state and runtime directories, copies a unique
# test payload with wl-copy, finds it through the client CLI, restores it (verifying
# the clipboard contents and intact history), clears history/live selection, and
# stops the daemon cleanly. Host configuration is snapshotted before/after and must
# stay unchanged; the daemon runs with temporary HOME/XDG_CONFIG_HOME too.
# The test payload is left cleared from the clipboard on exit.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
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
for tool in wl-copy wl-paste python3 blood; do
    command -v "$tool" >/dev/null 2>&1 || { echo "skip: $tool unavailable" >&2; exit 2; }
done

WORK_BASE="${PROCHEIRO_LIVE_TMP:-/tmp/opencode}"
mkdir -p "$WORK_BASE"
WORK=$(mktemp -d "$WORK_BASE/proch21-live.XXXXXX")
RUN="$WORK/run"
STATE="$WORK/state"
CONFIG="$WORK/config"
HOME_TMP="$WORK/home"
DPID=0
TOUCHED=0

cleanup() {
    if [ "$DPID" != 0 ]; then
        kill "$DPID" 2>/dev/null || true
        wait "$DPID" 2>/dev/null || true
    fi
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
[ -x "$DAEMON_BIN" ] || { echo "daemon binary is not executable: $DAEMON_BIN" >&2; exit 2; }
[ -x "$CLIENT_BIN" ] || { echo "client binary is not executable: $CLIENT_BIN" >&2; exit 2; }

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
DPID=$!

i=0
while [ ! -S "$RUN/procheiro/procheiro.sock" ] && [ "$i" -lt 100 ]; do
    kill -0 "$DPID" 2>/dev/null || { cat "$WORK/daemon.err" >&2; echo "daemon exited before socket bind" >&2; exit 1; }
    sleep 0.05
    i=$((i + 1))
done
[ -S "$RUN/procheiro/procheiro.sock" ] || { cat "$WORK/daemon.err" >&2; echo "daemon socket missing" >&2; exit 1; }
[ "$(stat -c '%a' "$RUN/procheiro/procheiro.sock" 2>/dev/null || true)" = "600" ] || {
    echo "daemon socket is not 0600" >&2
    exit 1
}

cli status --json >"$WORK/status.initial.json"
cli doctor >"$WORK/doctor.txt"
grep -q 'PASS database:' "$WORK/doctor.txt" || { cat "$WORK/doctor.txt" >&2; echo "doctor database check failed" >&2; exit 1; }
grep -q 'PASS wayland:' "$WORK/doctor.txt" || { cat "$WORK/doctor.txt" >&2; echo "doctor wayland check failed" >&2; exit 1; }
grep -q 'doctor: all checks passed' "$WORK/doctor.txt" || { cat "$WORK/doctor.txt" >&2; echo "doctor failed" >&2; exit 1; }

PAYLOAD="procheiro-live-${RANDOM}-$$-$(date +%s)"
printf '%s' "$PAYLOAD" >"$WORK/payload.txt"
TOUCHED=1
wl-copy --type 'text/plain;charset=utf-8' <"$WORK/payload.txt"

# Poll CLI search until the unique payload is indexed.
i=0
FOUND_ID=""
while [ "$i" -lt 100 ]; do
    cli search "$PAYLOAD" --json >"$WORK/search.json" 2>/dev/null || true
    FOUND_ID=$(python3 - "$WORK/search.json" <<'PY'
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
    [ -n "$FOUND_ID" ] && break
    sleep 0.05
    i=$((i + 1))
done
[ -n "$FOUND_ID" ] || { cat "$WORK/daemon.err" >&2; echo "payload not captured/searchable through CLI" >&2; exit 1; }

cli list --json >"$WORK/list.json"
python3 - "$WORK/list.json" "$FOUND_ID" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
target = int(sys.argv[2])
ids = [e["id"] for e in data.get("entries", [])]
assert target in ids, "captured id missing from list"
PY

cli copy "$FOUND_ID" --json >"$WORK/copy.json"
python3 - "$WORK/copy.json" "$FOUND_ID" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data.get("copied") is True, "copy result was not copied"
assert int(data.get("id", -1)) == int(sys.argv[2]), "copy id mismatch"
PY

# Wait for the fresh source to serve the restored payload.
i=0
RESTORED=0
while [ "$i" -lt 100 ]; do
    if wl-paste --no-newline >"$WORK/restored.txt" 2>/dev/null; then
        if cmp -s "$WORK/payload.txt" "$WORK/restored.txt"; then
            RESTORED=1
            break
        fi
    fi
    sleep 0.05
    i=$((i + 1))
done
[ "$RESTORED" = 1 ] || { cat "$WORK/daemon.err" >&2; echo "restored clipboard payload mismatch" >&2; exit 1; }

# History remains intact after restore.
cli status --json >"$WORK/status.after-copy.json"
python3 - "$WORK/status.after-copy.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["entries"] >= 1, "history was not intact after copy"
assert data["daemon_version"] == "0.1.0", "unexpected daemon version"
assert data["protocol_version"] == 1, "unexpected protocol version"
PY

# Clear history and the daemon-owned live selection.
cli clear --json >"$WORK/clear.json"
python3 - "$WORK/clear.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["entries_remaining"] == 0, "entries remain after clear"
assert data["bytes_remaining"] == 0, "bytes remain after clear"
assert data["selection_cleared"] is True, "daemon-owned live selection was not cleared"
PY
i=0
CLEARED=0
while [ "$i" -lt 40 ]; do
    if ! wl-paste --list-types >"$WORK/types.after-clear.txt" 2>&1; then
        CLEARED=1
        break
    fi
    if grep -q 'Nothing is copied' "$WORK/types.after-clear.txt" 2>/dev/null; then
        CLEARED=1
        break
    fi
    sleep 0.05
    i=$((i + 1))
done
[ "$CLEARED" = 1 ] || { cat "$WORK/types.after-clear.txt" >&2; cat "$WORK/daemon.err" >&2; echo "live selection still present after clear" >&2; exit 1; }

# Sensitive offers (x-kde-passwordManagerHint) must not be persisted.
SECRET_PAYLOAD="p21secret${RANDOM}$$"
printf '%s' "$SECRET_PAYLOAD" | wl-copy --sensitive --type 'text/plain;charset=utf-8'
sleep 0.6
cli search "$SECRET_PAYLOAD" --json >"$WORK/secret-search.json"
python3 - "$WORK/secret-search.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert len(data.get("entries", [])) == 0, "sensitive offer was persisted"
PY
cli status --json >"$WORK/status.after-secret.json"
python3 - "$WORK/status.after-secret.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["entries"] == 0, "sensitive offer changed stored entries"
PY

# Graceful SIGTERM shutdown: empty status, exit 0, socket/lock removed.
kill -TERM "$DPID"
i=0
while kill -0 "$DPID" 2>/dev/null && [ "$i" -lt 100 ]; do
    sleep 0.05
    i=$((i + 1))
done
WAIT_RC=0
wait "$DPID" || WAIT_RC=$?
DPID=0
[ "$WAIT_RC" -eq 0 ] || { cat "$WORK/daemon.err" >&2; echo "daemon exit status $WAIT_RC" >&2; exit 1; }
[ ! -e "$RUN/procheiro/procheiro.sock" ] || { echo "socket remained after shutdown" >&2; exit 1; }
[ ! -e "$RUN/procheiro/procheiro.lock" ] || { echo "lock remained after shutdown" >&2; exit 1; }

snapshot_host_config >"$WORK/config.after"
if ! cmp -s "$WORK/config.before" "$WORK/config.after"; then
    echo "host configuration changed during daemon smoke" >&2
    diff -u "$WORK/config.before" "$WORK/config.after" >&2 || true
    exit 1
fi
if [ -s "$WORK/daemon.err" ]; then
    cat "$WORK/daemon.err" >&2
fi

echo "live daemon smoke ok: captured id=$FOUND_ID, CLI search/list, restored payload ($(wc -c <"$WORK/payload.txt" | tr -d ' ') bytes), clear removed live selection, sensitive skipped, graceful shutdown, host config unchanged"
