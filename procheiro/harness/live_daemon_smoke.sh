#!/bin/sh
# Live Hyprland smoke for the Procheiro server and CLI.
#
# Exercises first-use auto-start with no pre-started server: human `status` starts a
# detached `procheiro serve` and prints one notice; JSON reuse stays silent; a second
# foreground `serve` refuses to replace the running server; concurrent fresh JSON
# starts converge on one server; a startup failure exits 3 with a bounded reason and
# no hang; then the smoke copies a unique test payload with wl-copy, finds it through
# the CLI, restores it, verifies history/clear/sensitive/privacy behavior, and stops
# the auto-started server cleanly. Host configuration is snapshotted before/after and
# must stay unchanged; the server runs with temporary HOME/XDG directories too. The
# test payload is left cleared from the clipboard on exit.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
. "$ROOT/procheiro/harness/live_smoke_common.sh"
PROCHEIRO_BIN="${PROCHEIRO_BIN:-}"

live_require_prerequisites wl-copy wl-paste python3
live_require_build_prerequisites
live_init_work proch21-live
SERVER_PID=0
SERVER_CHILD=0
EXTRA_SERVER_PID=0
TOUCHED=0

cleanup() {
    live_terminate "$SERVER_PID"
    live_terminate "$EXTRA_SERVER_PID"
    live_cleanup
}
trap cleanup EXIT

live_build_binaries

# First use with no server: human status auto-starts the background server and
# prints exactly one stderr notice while stdout stays clean command output.
TOUCHED=1
live_clear_selection
if ! cli status >"$WORK/status.human" 2>"$WORK/status.human.err"; then
    cat "$WORK/status.human.err" >&2
    echo "first-use human status failed" >&2
    exit 1
fi
grep -q 'daemon_version: 0.1.0' "$WORK/status.human" || { cat "$WORK/status.human" >&2; echo "first-use status output missing daemon version" >&2; exit 1; }
if [ "$(wc -l <"$WORK/status.human.err" | tr -d ' ')" != "1" ] ||
   ! grep -qx 'Starting background server...' "$WORK/status.human.err"; then
    cat "$WORK/status.human.err" >&2
    echo "first-use human status did not print exactly one startup notice" >&2
    exit 1
fi
i=0
while [ ! -S "$RUN/procheiro/procheiro.sock" ] && [ "$i" -lt 100 ]; do
    sleep 0.05
    i=$((i + 1))
done
[ -S "$RUN/procheiro/procheiro.sock" ] || { echo "auto-started server socket missing" >&2; exit 1; }
SERVER_PID=$(live_find_server_pid "$RUN" "$STATE")
[ -n "$SERVER_PID" ] || { echo "auto-started server process not found" >&2; exit 1; }
if [ "$(stat -c '%a' "$RUN/procheiro/procheiro.sock" 2>/dev/null || true)" != "600" ]; then
    echo "auto-started server socket is not 0600" >&2
    exit 1
fi
if [ "$(stat -c '%a' "$RUN/procheiro" 2>/dev/null || true)" != "700" ]; then
    echo "auto-started runtime directory is not 0700" >&2
    exit 1
fi

# Reuse: JSON status stays silent, returns valid JSON, and targets the same server.
cli status --json >"$WORK/status.initial.json" 2>"$WORK/status.initial.err"
if [ -s "$WORK/status.initial.err" ]; then
    cat "$WORK/status.initial.err" >&2
    echo "reused server JSON status was not silent" >&2
    exit 1
fi
python3 - "$WORK/status.initial.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data["entries"] == 0, "fresh state directory is not empty"
assert data["daemon_version"] == "0.1.0", "unexpected daemon version"
assert data["protocol_version"] == 1, "unexpected protocol version"
PY
[ "$(live_find_server_pid "$RUN" "$STATE")" = "$SERVER_PID" ] || { echo "reuse started a different server" >&2; exit 1; }
[ "$(live_server_pids "$RUN" "$STATE" | wc -l | tr -d ' ')" = "1" ] || { echo "expected exactly one server after reuse" >&2; exit 1; }

cli doctor >"$WORK/doctor.txt" 2>"$WORK/doctor.err"
if [ -s "$WORK/doctor.err" ]; then
    cat "$WORK/doctor.err" >&2
    echo "doctor printed unexpected stderr while reusing the server" >&2
    exit 1
fi
grep -q 'PASS database:' "$WORK/doctor.txt" || { cat "$WORK/doctor.txt" >&2; echo "doctor database check failed" >&2; exit 1; }
grep -q 'PASS wayland:' "$WORK/doctor.txt" || { cat "$WORK/doctor.txt" >&2; echo "doctor wayland check failed" >&2; exit 1; }
grep -q 'doctor: all checks passed' "$WORK/doctor.txt" || { cat "$WORK/doctor.txt" >&2; echo "doctor failed" >&2; exit 1; }

# `serve` never spawns or replaces another server: a second foreground serve fails
# against the lock and the running server stays intact.
serve_rc=0
cli serve >"$WORK/serve.second.out" 2>"$WORK/serve.second.err" || serve_rc=$?
if [ "$serve_rc" -eq 0 ]; then
    echo "second foreground serve unexpectedly succeeded" >&2
    exit 1
fi
grep -q 'daemon: another daemon is already running' "$WORK/serve.second.err" || {
    cat "$WORK/serve.second.err" >&2
    echo "second serve did not report the lock holder" >&2
    exit 1
}
[ "$(live_find_server_pid "$RUN" "$STATE")" = "$SERVER_PID" ] || { echo "second serve replaced the running server" >&2; exit 1; }
[ "$(live_server_pids "$RUN" "$STATE" | wc -l | tr -d ' ')" = "1" ] || { echo "serve spawned another server" >&2; exit 1; }
cli status --json >/dev/null 2>"$WORK/status.after-serve.err"
[ ! -s "$WORK/status.after-serve.err" ] || { cat "$WORK/status.after-serve.err" >&2; echo "server unhealthy after rejected second serve" >&2; exit 1; }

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
[ -n "$FOUND_ID" ] || { [ -f "$WORK/server.err" ] && cat "$WORK/server.err" >&2; echo "payload not captured/searchable through CLI" >&2; exit 1; }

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
[ "$RESTORED" = 1 ] || { echo "restored clipboard payload mismatch" >&2; exit 1; }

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
[ "$CLEARED" = 1 ] || { cat "$WORK/types.after-clear.txt" >&2; echo "live selection still present after clear" >&2; exit 1; }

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

# Graceful SIGTERM shutdown: empty status, socket/lock removed.
live_stop_server
[ -d "$STATE/procheiro" ] || { echo "state directory was removed on shutdown" >&2; exit 1; }

# Concurrent fresh starts with JSON clients: both succeed silently, converging on one
# auto-started server.
CRUN="$WORK/concurrent/run"
CSTATE="$WORK/concurrent/state"
CCONFIG="$WORK/concurrent/config"
CHOME="$WORK/concurrent/home"
CCACHE="$WORK/concurrent/cache"
mkdir -p "$CRUN" "$CSTATE" "$CCONFIG" "$CHOME" "$CCACHE"
chmod 700 "$CRUN" "$CSTATE" "$CCONFIG" "$CHOME" "$CCACHE"
ccli() {
    env XDG_RUNTIME_DIR="$CRUN" XDG_STATE_HOME="$CSTATE" XDG_CONFIG_HOME="$CCONFIG" HOME="$CHOME" \
        XDG_CACHE_HOME="$CCACHE" WAYLAND_DISPLAY="$WAYLAND_ABS" "$PROCHEIRO_BIN" "$@"
}
rc1=0
rc2=0
ccli status --json >"$WORK/c1.json" 2>"$WORK/c1.err" &
C1=$!
ccli status --json >"$WORK/c2.json" 2>"$WORK/c2.err" &
C2=$!
wait "$C1" || rc1=$?
wait "$C2" || rc2=$?
[ "$rc1" -eq 0 ] || { cat "$WORK/c1.err" >&2; echo "first concurrent client failed: $rc1" >&2; exit 1; }
[ "$rc2" -eq 0 ] || { cat "$WORK/c2.err" >&2; echo "second concurrent client failed: $rc2" >&2; exit 1; }
if [ -s "$WORK/c1.err" ] || [ -s "$WORK/c2.err" ]; then
    cat "$WORK/c1.err" "$WORK/c2.err" >&2
    echo "JSON auto-start printed a human notice" >&2
    exit 1
fi
python3 - "$WORK/c1.json" "$WORK/c2.json" <<'PY'
import json, sys
for path in sys.argv[1:]:
    data = json.load(open(path))
    assert data["daemon_version"] == "0.1.0", "concurrent client got wrong daemon"
    assert data["protocol_version"] == 1, "concurrent client got wrong protocol"
PY
EXTRA_SERVER_PID=$(live_find_server_pid "$CRUN" "$CSTATE")
[ -n "$EXTRA_SERVER_PID" ] || { echo "concurrent auto-start did not leave a server" >&2; exit 1; }
[ "$(live_server_pids "$CRUN" "$CSTATE" | wc -l | tr -d ' ')" = "1" ] || { echo "concurrent fresh starts left duplicate servers" >&2; exit 1; }

# Startup failure reports a bounded reason and never hangs: block the state directory
# with a regular file so the spawned server exits immediately.
FRUN="$WORK/fail/run"
FSTATE="$WORK/fail/state"
FCONFIG="$WORK/fail/config"
FHOME="$WORK/fail/home"
FCACHE="$WORK/fail/cache"
mkdir -p "$FRUN" "$FSTATE" "$FCONFIG" "$FHOME" "$FCACHE"
chmod 700 "$FRUN" "$FSTATE" "$FCONFIG" "$FHOME" "$FCACHE"
printf 'not a directory' >"$FSTATE/procheiro"
chmod 600 "$FSTATE/procheiro"
fccli() {
    env XDG_RUNTIME_DIR="$FRUN" XDG_STATE_HOME="$FSTATE" XDG_CONFIG_HOME="$FCONFIG" HOME="$FHOME" \
        XDG_CACHE_HOME="$FCACHE" WAYLAND_DISPLAY="$WAYLAND_ABS" "$PROCHEIRO_BIN" "$@"
}
fail_start=$(date +%s)
fail_rc=0
fccli status --json >"$WORK/fail.json.out" 2>"$WORK/fail.json.err" || fail_rc=$?
fail_elapsed=$(( $(date +%s) - fail_start ))
if [ "$fail_rc" -ne 3 ]; then
    cat "$WORK/fail.json.err" >&2
    echo "startup failure JSON exit was $fail_rc, expected 3" >&2
    exit 1
fi
if [ "$fail_elapsed" -gt 5 ]; then
    echo "startup failure took ${fail_elapsed}s; expected a prompt bounded failure" >&2
    exit 1
fi
if grep -q 'Starting background server...' "$WORK/fail.json.err"; then
    cat "$WORK/fail.json.err" >&2
    echo "JSON startup failure printed a human notice" >&2
    exit 1
fi
python3 - "$WORK/fail.json.err" <<'PY'
import json, sys
raw = open(sys.argv[1]).read().strip()
assert "\n" not in raw, "JSON error was not one line"
body = json.loads(raw)
assert body.get("code") == "daemon_unavailable", body
msg = body.get("message", "")
assert msg.startswith("background server failed to start:"), msg
assert "state directory is unavailable" in msg, msg
assert len(msg.encode()) <= 512, "startup failure reason is not bounded"
PY
fail_human_rc=0
fccli status >"$WORK/fail.human.out" 2>"$WORK/fail.human.err" || fail_human_rc=$?
[ "$fail_human_rc" -eq 3 ] || { cat "$WORK/fail.human.err" >&2; echo "startup failure human exit was $fail_human_rc, expected 3" >&2; exit 1; }
if [ "$(grep -c '^Starting background server\.\.\.$' "$WORK/fail.human.err" || true)" != "1" ]; then
    cat "$WORK/fail.human.err" >&2
    echo "human startup failure did not print exactly one notice" >&2
    exit 1
fi
grep -q 'background server failed to start: state directory is unavailable' "$WORK/fail.human.err" || {
    cat "$WORK/fail.human.err" >&2
    echo "human startup failure missing bounded reason" >&2
    exit 1
}
[ -z "$(live_server_pids "$FRUN" "$FSTATE")" ] || { echo "failed startup left a server process" >&2; exit 1; }

# Stop the concurrent auto-started server cleanly.
old_run="$RUN"
old_state="$STATE"
RUN="$CRUN"
STATE="$CSTATE"
SERVER_PID="$EXTRA_SERVER_PID"
EXTRA_SERVER_PID=0
SERVER_CHILD=0
live_stop_server
RUN="$old_run"
STATE="$old_state"

live_assert_host_config_unchanged "server smoke"

echo "live server smoke ok: first-use human auto-start notice, JSON reuse silence, doctor passed, second serve rejected by lock, captured id=$FOUND_ID, CLI search/list, restored payload ($(wc -c <"$WORK/payload.txt" | tr -d ' ') bytes), clear removed live selection, sensitive skipped, graceful auto-started server shutdown, concurrent JSON starts converged on one server, startup failure bounded exit 3, host config unchanged"
