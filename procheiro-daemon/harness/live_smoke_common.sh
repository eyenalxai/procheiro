#!/bin/sh
# Shared setup and assertions for the live Hyprland daemon smoke scripts.
# Source this file after defining ROOT; it uses POSIX sh only.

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

# POSIX-safe random payload suffix; scripts that source this file require python3.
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
    live_work_base="${PROCHEIRO_LIVE_TMP:-/tmp/opencode}"
    mkdir -p "$live_work_base"
    WORK=$(mktemp -d "$live_work_base/$prefix.XXXXXX")
    RUN="$WORK/run"
    STATE="$WORK/state"
    CONFIG="$WORK/config"
    HOME_TMP="$WORK/home"
    mkdir -p "$RUN" "$STATE" "$CONFIG" "$HOME_TMP"
    chmod 700 "$RUN" "$STATE" "$CONFIG" "$HOME_TMP"
    case "$WAYLAND_DISPLAY" in
        /*) WAYLAND_ABS="$WAYLAND_DISPLAY" ;;
        *) WAYLAND_ABS="${XDG_RUNTIME_DIR}/$WAYLAND_DISPLAY" ;;
    esac
    snapshot_host_config >"$WORK/config.before"
}

live_build_binaries() {
    if [ -z "$DAEMON_BIN" ]; then
        DAEMON_BIN="$WORK/procheiro-daemon"
        (cd "$ROOT" && blood --db "$WORK/blood-db" build procheiro_daemon.main -o "$DAEMON_BIN" >/dev/null)
    fi
    if [ -z "$CLIENT_BIN" ]; then
        CLIENT_BIN="$WORK/procheiro-client"
        (cd "$ROOT" && blood --db "$WORK/blood-db" build procheiro_client.main -o "$CLIENT_BIN" >/dev/null)
    fi
    if [ ! -x "$DAEMON_BIN" ]; then
        echo "daemon binary is not executable: $DAEMON_BIN" >&2
        exit 2
    fi
    if [ ! -x "$CLIENT_BIN" ]; then
        echo "client binary is not executable: $CLIENT_BIN" >&2
        exit 2
    fi
}

cli() {
    env XDG_RUNTIME_DIR="$RUN" XDG_STATE_HOME="$STATE" XDG_CONFIG_HOME="$CONFIG" HOME="$HOME_TMP" \
        "$CLIENT_BIN" "$@"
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

live_start_daemon() {
    # Start from an empty selection so the daemon's initial snapshot cannot seed state.
    TOUCHED=1
    live_clear_selection
    env XDG_RUNTIME_DIR="$RUN" XDG_STATE_HOME="$STATE" XDG_CONFIG_HOME="$CONFIG" HOME="$HOME_TMP" \
        XDG_CACHE_HOME="$WORK/cache" WAYLAND_DISPLAY="$WAYLAND_ABS" \
        "$DAEMON_BIN" >"$WORK/daemon.out" 2>"$WORK/daemon.err" &
    DAEMON_PID=$!
    i=0
    while [ ! -S "$RUN/procheiro/procheiro.sock" ] && [ "$i" -lt 100 ]; do
        if ! kill -0 "$DAEMON_PID" 2>/dev/null; then
            cat "$WORK/daemon.err" >&2
            echo "daemon exited before socket bind" >&2
            exit 1
        fi
        sleep 0.05
        i=$((i + 1))
    done
    if [ ! -S "$RUN/procheiro/procheiro.sock" ]; then
        cat "$WORK/daemon.err" >&2
        echo "daemon socket missing" >&2
        exit 1
    fi
    if [ "$(stat -c '%a' "$RUN/procheiro/procheiro.sock" 2>/dev/null || true)" != "600" ]; then
        echo "daemon socket is not 0600" >&2
        exit 1
    fi
}

live_stop_daemon() {
    kill -TERM "$DAEMON_PID"
    i=0
    while kill -0 "$DAEMON_PID" 2>/dev/null && [ "$i" -lt 100 ]; do
        sleep 0.05
        i=$((i + 1))
    done
    wait_rc=0
    wait "$DAEMON_PID" || wait_rc=$?
    DAEMON_PID=0
    if [ "$wait_rc" -ne 0 ]; then
        cat "$WORK/daemon.err" >&2
        echo "daemon exit status $wait_rc" >&2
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
    if [ -s "$WORK/daemon.err" ]; then
        cat "$WORK/daemon.err" >&2
    fi
}
