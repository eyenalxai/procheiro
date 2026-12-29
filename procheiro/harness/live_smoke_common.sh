#!/bin/sh
# Shared setup and assertions for the live Hyprland Procheiro smoke scripts.
# Source this file after defining ROOT; it uses POSIX sh only.

BLOOD_SRC="${BLOOD_SRC:-}"
BLOOD_CC="${BLOOD_CC:-}"
PROCHEIRO_BIN="${PROCHEIRO_BIN:-}"
PROCHEIRO_REPO_ROOT="${PROCHEIRO_REPO_ROOT:-$ROOT}"
export PROCHEIRO_REPO_ROOT

procheiro_dev_cmd() {
    if [ -n "${PROCHEIRO_DEV_BIN:-}" ]; then
        "$PROCHEIRO_DEV_BIN" "$@"
    elif command -v procheiro-dev >/dev/null 2>&1; then
        procheiro-dev "$@"
    else
        echo "procheiro-dev unavailable (run inside 'nix develop' or set PROCHEIRO_DEV_BIN)" >&2
        exit 2
    fi
}

live_require_prerequisites() {
    if [ -z "${WAYLAND_DISPLAY:-}" ] || [ -z "${XDG_RUNTIME_DIR:-}" ]; then
        echo "live smoke prerequisite missing: WAYLAND_DISPLAY/XDG_RUNTIME_DIR is not set" >&2
        exit 2
    fi
    if ! command -v hyprctl >/dev/null 2>&1 || ! hyprctl version >/dev/null 2>&1; then
        echo "live smoke prerequisite missing: no reachable Hyprland session" >&2
        exit 2
    fi
    for tool in "$@"; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            echo "live smoke prerequisite missing: $tool unavailable" >&2
            exit 2
        fi
    done
}

live_require_procheiro_dev() {
    label="$1"
    if [ -n "${PROCHEIRO_DEV_BIN:-}" ]; then
        if [ ! -f "$PROCHEIRO_DEV_BIN" ] || [ ! -x "$PROCHEIRO_DEV_BIN" ]; then
            echo "$label prerequisite missing: PROCHEIRO_DEV_BIN is not executable: $PROCHEIRO_DEV_BIN" >&2
            exit 2
        fi
    else
        resolved=$(command -v procheiro-dev 2>/dev/null || true)
        if [ -z "$resolved" ]; then
            echo "$label prerequisite missing: procheiro-dev unavailable (run inside 'nix develop' or set PROCHEIRO_DEV_BIN)" >&2
            exit 2
        fi
        if [ ! -f "$resolved" ] || [ ! -x "$resolved" ]; then
            echo "$label prerequisite missing: procheiro-dev is not executable: $resolved" >&2
            exit 2
        fi
        PROCHEIRO_DEV_BIN="$resolved"
    fi
}

live_require_build_prerequisites() {
    label="${1:-live smoke}"
    need_dev="${2:-build}"
    if [ -n "${PROCHEIRO_BIN:-}" ]; then
        if [ ! -f "$PROCHEIRO_BIN" ] || [ ! -x "$PROCHEIRO_BIN" ]; then
            echo "$label prerequisite missing: PROCHEIRO_BIN is not executable: $PROCHEIRO_BIN" >&2
            exit 2
        fi
        if [ "$need_dev" = "fake-daemon" ]; then
            live_require_procheiro_dev "$label"
        fi
        return 0
    fi
    live_require_procheiro_dev "$label"
    command -v blood >/dev/null 2>&1 || {
        echo "$label prerequisite missing: blood unavailable (run inside 'nix develop')" >&2
        exit 2
    }
    [ -n "$BLOOD_CC" ] || {
        echo "$label prerequisite missing: BLOOD_CC is not set (run inside 'nix develop')" >&2
        exit 2
    }
    [ -f "$BLOOD_CC" ] && [ -x "$BLOOD_CC" ] || {
        echo "$label prerequisite missing: BLOOD_CC wrapper $BLOOD_CC is not executable" >&2
        exit 2
    }
    [ -n "$BLOOD_SRC" ] || {
        echo "$label prerequisite missing: BLOOD_SRC is not set (run inside 'nix develop')" >&2
        exit 2
    }
    [ -d "$BLOOD_SRC/pkg/ui" ] || {
        echo "$label prerequisite missing: BLOOD_SRC=$BLOOD_SRC has no pkg/ui" >&2
        exit 2
    }
    [ -d "$BLOOD_SRC/pkg/abi" ] || {
        echo "$label prerequisite missing: BLOOD_SRC=$BLOOD_SRC has no pkg/abi" >&2
        exit 2
    }
    [ -d "$BLOOD_SRC/pkg/color" ] || {
        echo "$label prerequisite missing: BLOOD_SRC=$BLOOD_SRC has no pkg/color" >&2
        exit 2
    }
    [ -d "$BLOOD_SRC/pkg/gpu" ] || {
        echo "$label prerequisite missing: BLOOD_SRC=$BLOOD_SRC has no pkg/gpu" >&2
        exit 2
    }
    [ -d "$BLOOD_SRC/pkg/motion" ] || {
        echo "$label prerequisite missing: BLOOD_SRC=$BLOOD_SRC has no pkg/motion" >&2
        exit 2
    }
    [ -d "$BLOOD_SRC/pkg/toml" ] || {
        echo "$label prerequisite missing: BLOOD_SRC=$BLOOD_SRC has no pkg/toml" >&2
        exit 2
    }
}

# Random payload suffix and /proc server discovery below require python3;
# sourcing this file alone does not.
live_nonce() {
    python3 -c 'import os; print(os.urandom(6).hex())'
}

snapshot_host_config() {
    {
        find "$HOME/.config/hypr" "$HOME/.config/omarchy" "$HOME/.config/systemd/user" \
            -type f -printf '%p %s %T@\n' 2>/dev/null || true
        find "$HOME/.local/state/procheiro" \
            -printf '%p %s %T@\n' 2>/dev/null || true
    } | sort
}

live_init_work() {
    prefix="$1"
    live_work_base="${PROCHEIRO_LIVE_TMP:-${TMPDIR:-/tmp}}"
    mkdir -p "$live_work_base"
    WORK=$(mktemp -d "$live_work_base/$prefix.XXXXXX")
    RUN="$WORK/run"
    STATE="$WORK/state"
    CONFIG="$WORK/config"
    HOME_TMP="$WORK/home"
    mkdir -p "$RUN" "$STATE" "$CONFIG" "$HOME_TMP" "$WORK/cache"
    chmod 700 "$RUN" "$STATE" "$CONFIG" "$HOME_TMP" "$WORK/cache"
    case "$WAYLAND_DISPLAY" in
        /*) WAYLAND_ABS="$WAYLAND_DISPLAY" ;;
        *) WAYLAND_ABS="${XDG_RUNTIME_DIR}/$WAYLAND_DISPLAY" ;;
    esac
    snapshot_host_config >"$WORK/config.before"
}

live_build_binaries() {
    if [ -z "$PROCHEIRO_BIN" ]; then
        PROCHEIRO_BIN="$WORK/procheiro"
        BLOOD_SRC="$BLOOD_SRC" BLOOD_CC="$BLOOD_CC" PROCHEIRO_BUILD_TMP="${PROCHEIRO_BUILD_TMP:-$WORK}" \
            procheiro_dev_cmd build -o "$PROCHEIRO_BIN" >/dev/null
    fi
    if [ ! -f "$PROCHEIRO_BIN" ] || [ ! -x "$PROCHEIRO_BIN" ]; then
        echo "procheiro binary is not executable: $PROCHEIRO_BIN" >&2
        exit 2
    fi
}

# Builds the single binary for harnesses that run its test-only shim harness mode.
live_build_harness_binary() {
    label="$1"
    fallback="$2"
    BIN="${HARNESS_BIN:-${PROCHEIRO_BIN:-}}"
    if [ -z "$BIN" ]; then
        live_require_build_prerequisites "$label"
        BIN="$fallback"
        BLOOD_SRC="$BLOOD_SRC" BLOOD_CC="$BLOOD_CC" \
            PROCHEIRO_BUILD_TMP="${PROCHEIRO_BUILD_TMP:-${TMPDIR:-/tmp}}" \
            procheiro_dev_cmd build -o "$BIN" >/dev/null
    fi
}

run_harness() {
    PROCHEIRO_HARNESS_MODE=1 "$BIN" "$@"
}

cli() {
    env XDG_RUNTIME_DIR="$RUN" XDG_STATE_HOME="$STATE" XDG_CONFIG_HOME="$CONFIG" HOME="$HOME_TMP" \
        XDG_CACHE_HOME="$WORK/cache" WAYLAND_DISPLAY="$WAYLAND_ABS" \
        "$PROCHEIRO_BIN" "$@"
}

live_show_server_err() {
    if [ -f "$WORK/server.err" ] && [ -s "$WORK/server.err" ]; then
        cat "$WORK/server.err" >&2
    fi
}

# Prints the PIDs of running `procheiro serve` processes whose environment matches the
# supplied runtime directory and optional state directory. Used to observe and stop
# auto-started background servers, which are detached and not shell children.
live_server_pids() {
    run_dir="$1"
    state_dir="${2:-}"
    python3 - "$PROCHEIRO_BIN" "$run_dir" "$state_dir" <<'PY'
import os, sys
bin_path = os.path.realpath(sys.argv[1])
run_dir = sys.argv[2]
state_dir = sys.argv[3]
need_run = ("XDG_RUNTIME_DIR=" + run_dir).encode()
need_state = ("XDG_STATE_HOME=" + state_dir).encode() if state_dir else None
matches = []
for name in sorted(os.listdir("/proc"), key=lambda s: (not s.isdigit(), int(s) if s.isdigit() else 0)):
    if not name.isdigit():
        continue
    try:
        cmd = open(f"/proc/{name}/cmdline", "rb").read().split(b"\0")
        env = open(f"/proc/{name}/environ", "rb").read().split(b"\0")
    except OSError:
        continue
    if len(cmd) < 2:
        continue
    exe = cmd[0].decode("utf-8", "replace")
    same = False
    try:
        same = os.path.realpath(exe) == bin_path
    except OSError:
        same = False
    if not same:
        try:
            same = os.path.realpath(f"/proc/{name}/exe") == bin_path
        except OSError:
            same = False
    if not same:
        continue
    args = [c.decode("utf-8", "replace") for c in cmd if c]
    if "serve" not in args[1:]:
        continue
    if need_run not in env:
        continue
    if need_state is not None and need_state not in env:
        continue
    matches.append(name)
for pid in matches:
    print(pid)
PY
}

live_find_server_pid() {
    run_dir="$1"
    state_dir="${2:-}"
    live_server_pids "$run_dir" "$state_dir" | head -n 1
}

live_terminate() {
    pid="$1"
    if [ "$pid" != 0 ]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
}

live_cleanup() {
    if [ "${TOUCHED:-0}" = 1 ]; then
        wl-copy --clear >/dev/null 2>&1 || true
    fi
    if [ -n "${WORK:-}" ]; then
        rm -rf "$WORK"
    fi
}

live_clear_selection() {
    wl-copy --clear >/dev/null 2>&1 || true
    i=0
    while [ "$i" -lt 40 ]; do
        if ! wl-paste --list-types >/dev/null 2>&1; then
            return 0
        fi
        sleep 0.05
        i=$((i + 1))
    done
}

live_start_server() {
    # Start from an empty selection so the server's initial snapshot cannot seed state.
    TOUCHED=1
    live_clear_selection
    env XDG_RUNTIME_DIR="$RUN" XDG_STATE_HOME="$STATE" XDG_CONFIG_HOME="$CONFIG" HOME="$HOME_TMP" \
        XDG_CACHE_HOME="$WORK/cache" WAYLAND_DISPLAY="$WAYLAND_ABS" \
        "$PROCHEIRO_BIN" serve >"$WORK/server.out" 2>"$WORK/server.err" &
    SERVER_PID=$!
    SERVER_CHILD=1
    i=0
    while [ ! -S "$RUN/procheiro/procheiro.sock" ] && [ "$i" -lt 100 ]; do
        if ! kill -0 "$SERVER_PID" 2>/dev/null; then
            live_show_server_err
            echo "server exited before socket bind" >&2
            exit 1
        fi
        sleep 0.05
        i=$((i + 1))
    done
    if [ ! -S "$RUN/procheiro/procheiro.sock" ]; then
        live_show_server_err
        echo "server socket missing" >&2
        exit 1
    fi
    if [ "$(stat -c '%a' "$RUN/procheiro/procheiro.sock" 2>/dev/null || true)" != "600" ]; then
        echo "server socket is not 0600" >&2
        exit 1
    fi
}

live_stop_server() {
    kill -TERM "$SERVER_PID" 2>/dev/null || true
    wait_rc=0
    if [ "${SERVER_CHILD:-0}" = 1 ]; then
        wait "$SERVER_PID" || wait_rc=$?
    else
        i=0
        while kill -0 "$SERVER_PID" 2>/dev/null && [ "$i" -lt 100 ]; do
            sleep 0.05
            i=$((i + 1))
        done
        if kill -0 "$SERVER_PID" 2>/dev/null; then
            echo "server did not exit after SIGTERM" >&2
            exit 1
        fi
    fi
    SERVER_PID=0
    SERVER_CHILD=0
    if [ "$wait_rc" -ne 0 ]; then
        live_show_server_err
        echo "server exit status $wait_rc" >&2
        exit 1
    fi
    if [ -e "$RUN/procheiro/procheiro.sock" ]; then
        echo "socket remained after shutdown" >&2
        exit 1
    fi
    if [ -e "$RUN/procheiro/procheiro.lock" ]; then
        echo "lock remained after shutdown" >&2
        exit 1
    fi
}

live_assert_host_config_unchanged() {
    label="$1"
    snapshot_host_config >"$WORK/config.after"
    if ! cmp -s "$WORK/config.before" "$WORK/config.after"; then
        echo "host configuration changed during $label" >&2
        diff -u "$WORK/config.before" "$WORK/config.after" >&2 || true
        exit 1
    fi
    live_show_server_err
}
