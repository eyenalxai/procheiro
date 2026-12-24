#!/bin/sh
# Live Hyprland smoke for the Procheiro server and CLI.
#
# Starts `procheiro serve` against temporary state and runtime directories, copies a
# unique test payload with wl-copy, finds it through the `procheiro` CLI, restores it
# (verifying the clipboard contents and intact history), clears history/live
# selection, and stops the server cleanly. Host configuration is snapshotted
# before/after and must stay unchanged; the server runs with temporary
# HOME/XDG_CONFIG_HOME too. The test payload is left cleared from the clipboard on exit.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/procheiro/harness/live_smoke_common.sh"
PROCHEIRO_BIN="${PROCHEIRO_BIN:-}"

live_require_prerequisites wl-copy wl-paste python3
live_require_build_prerequisites
live_init_work proch21-live
SERVER_PID=0
TOUCHED=0

cleanup() {
    live_terminate "$SERVER_PID"
    live_cleanup
}
trap cleanup EXIT

live_build_binaries
live_start_server

cli status --json >"$WORK/status.initial.json"
cli doctor >"$WORK/doctor.txt"
grep -q 'PASS database:' "$WORK/doctor.txt" || { cat "$WORK/doctor.txt" >&2; echo "doctor database check failed" >&2; exit 1; }
grep -q 'PASS wayland:' "$WORK/doctor.txt" || { cat "$WORK/doctor.txt" >&2; echo "doctor wayland check failed" >&2; exit 1; }
grep -q 'doctor: all checks passed' "$WORK/doctor.txt" || { cat "$WORK/doctor.txt" >&2; echo "doctor failed" >&2; exit 1; }

PAYLOAD="procheiro-live-$(live_nonce)"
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
[ -n "$FOUND_ID" ] || { cat "$WORK/server.err" >&2; echo "payload not captured/searchable through CLI" >&2; exit 1; }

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
[ "$RESTORED" = 1 ] || { cat "$WORK/server.err" >&2; echo "restored clipboard payload mismatch" >&2; exit 1; }

# History remains intact after restore.
cli status --json >"$WORK/status.after-copy.json"
python3 - "$WORK/status.after-copy.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["entries"] >= 1, "history was not intact after copy"
assert data["daemon_version"] == "0.1.0", "unexpected daemon version"
assert data["protocol_version"] == 1, "unexpected protocol version"
PY

# Clear history and the server-owned live selection.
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
[ "$CLEARED" = 1 ] || { cat "$WORK/types.after-clear.txt" >&2; cat "$WORK/server.err" >&2; echo "live selection still present after clear" >&2; exit 1; }

# Sensitive offers (x-kde-passwordManagerHint) must not be persisted.
SECRET_PAYLOAD="p21secret$(live_nonce)"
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
live_stop_server
live_assert_host_config_unchanged "server smoke"

echo "live server smoke ok: captured id=$FOUND_ID, CLI search/list, restored payload ($(wc -c <"$WORK/payload.txt" | tr -d ' ') bytes), clear removed live selection, sensitive skipped, graceful shutdown, host config unchanged"
