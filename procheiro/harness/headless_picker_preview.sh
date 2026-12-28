#!/bin/sh
# Capture the real Procheiro picker inside an isolated headless Sway compositor.
# The picker uses the fake daemon fixtures over a private runtime directory and
# never touches the live Hyprland session, clipboard, or user state.
#
# Usage: procheiro/harness/headless_picker_preview.sh [-o OUT]
#            [--size WxH | --width W --height H] [--type TEXT] [--key KEY]
#   -o OUT        output PNG path (default: <repo>/bin/picker-preview.png)
#   --size WxH    logical picker size in positive integers (default: 720x480)
#   --width W     logical picker width; requires --height H
#   --height H    logical picker height; requires --width W
#   --type TEXT   type text into the picker search field before capture
#   --key KEY     send one wtype key name after optional text before capture
#
# A requested size sizes the headless output and capture crop to WxH and passes
# PROCHEIRO_PICKER_SIZE to the picker. Without a size option the default 720x480
# picker is centered in the default 1024x768 output.
#
# Environment: PROCHEIRO_BIN prebuilt binary; otherwise builds via build.sh.
#               BLOOD_SRC, BLOOD_CC, PROCHEIRO_BUILD_TMP as for build.sh
#               (supplied inside the Nix dev shell).
#               PROCHEIRO_LIVE_TMP temporary run parent (default $TMPDIR or /tmp).
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
BLOOD_SRC="${BLOOD_SRC:-}"
BLOOD_CC="${BLOOD_CC:-}"
PROCHEIRO_BIN="${PROCHEIRO_BIN:-}"
OUT="$ROOT/bin/picker-preview.png"
TYPE_TEXT=""
KEY=""
HAS_TYPE=0
HAS_KEY=0
PICKER_W=720
PICKER_H=480
HAS_SIZE=0
HAS_WIDTH=0
HAS_HEIGHT=0
WIDTH=""
HEIGHT=""

usage() {
    cat >&2 <<EOF
usage: $0 [-o OUT] [--size WxH | --width W --height H] [--type TEXT] [--key KEY]
  -o OUT        output PNG path (default: <repo>/bin/picker-preview.png)
  --size WxH    logical picker size in positive integers (default: 720x480)
  --width W     logical picker width; requires --height H
  --height H    logical picker height; requires --width W
  --type TEXT   type text into the picker search field before capture
  --key KEY     send one wtype key name after optional text before capture
EOF
}

fail_usage() {
    echo "$1" >&2
    usage
    exit 2
}

normalize_positive() {
    _np_value="$1"
    case "$_np_value" in
        ''|*[!0-9]*) return 1 ;;
    esac
    while [ "${#_np_value}" -gt 1 ] && [ "${_np_value#0}" != "$_np_value" ]; do
        _np_value="${_np_value#0}"
    done
    [ "$_np_value" != "0" ] || return 1
    # Cap positive sizes at 9 digits so shell arithmetic and Sway modes stay bounded.
    [ "${#_np_value}" -le 9 ] || return 1
    NORMALIZED="$_np_value"
    return 0
}

parse_size_pair() {
    _ps_value="$1"
    case "$_ps_value" in
        *x*) ;;
        *) return 1 ;;
    esac
    _ps_w="${_ps_value%%x*}"
    _ps_h="${_ps_value#*x}"
    case "$_ps_h" in
        *x*) return 1 ;;
    esac
    normalize_positive "$_ps_w" || return 1
    _ps_w="$NORMALIZED"
    normalize_positive "$_ps_h" || return 1
    _ps_h="$NORMALIZED"
    PARSED_W="$_ps_w"
    PARSED_H="$_ps_h"
    return 0
}

while [ $# -gt 0 ]; do
    case "$1" in
        -o)
            [ $# -ge 2 ] || { usage; exit 2; }
            OUT="$2"
            shift 2
            ;;
        --size)
            [ $# -ge 2 ] || { usage; exit 2; }
            parse_size_pair "$2" || fail_usage "invalid size: $2 (expected WxH positive integers)"
            PICKER_W="$PARSED_W"
            PICKER_H="$PARSED_H"
            HAS_SIZE=1
            shift 2
            ;;
        --width)
            [ $# -ge 2 ] || { usage; exit 2; }
            normalize_positive "$2" || fail_usage "invalid width: $2 (expected positive integer)"
            WIDTH="$NORMALIZED"
            HAS_WIDTH=1
            shift 2
            ;;
        --height)
            [ $# -ge 2 ] || { usage; exit 2; }
            normalize_positive "$2" || fail_usage "invalid height: $2 (expected positive integer)"
            HEIGHT="$NORMALIZED"
            HAS_HEIGHT=1
            shift 2
            ;;
        --type)
            [ $# -ge 2 ] || { usage; exit 2; }
            TYPE_TEXT="$2"
            HAS_TYPE=1
            shift 2
            ;;
        --key)
            [ $# -ge 2 ] || { usage; exit 2; }
            KEY="$2"
            HAS_KEY=1
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            fail_usage "unknown argument: $1"
            ;;
    esac
done

if [ "$HAS_SIZE" = 1 ] && { [ "$HAS_WIDTH" = 1 ] || [ "$HAS_HEIGHT" = 1 ]; }; then
    fail_usage "--size cannot be combined with --width or --height"
fi
if [ "$HAS_WIDTH" != "$HAS_HEIGHT" ]; then
    fail_usage "--width and --height must be provided together"
fi
if [ "$HAS_WIDTH" = 1 ]; then
    PICKER_W="$WIDTH"
    PICKER_H="$HEIGHT"
fi

case "$OUT" in
    /*) ;;
    *) OUT="$PWD/$OUT" ;;
esac

for tool in sway wtype grim python3; do
    command -v "$tool" >/dev/null 2>&1 || { echo "missing prerequisite: $tool" >&2; exit 2; }
done

if [ -z "$PROCHEIRO_BIN" ]; then
    command -v blood >/dev/null 2>&1 || { echo "missing blood on PATH (run inside 'nix develop')" >&2; exit 2; }
    [ -n "$BLOOD_CC" ] || { echo "missing BLOOD_CC; run inside 'nix develop' or set BLOOD_CC" >&2; exit 2; }
    [ -x "$BLOOD_CC" ] || { echo "BLOOD_CC is not executable: $BLOOD_CC" >&2; exit 2; }
    [ -n "$BLOOD_SRC" ] || { echo "missing BLOOD_SRC; run inside 'nix develop' or set BLOOD_SRC" >&2; exit 2; }
fi

mkdir -p "$(dirname -- "$OUT")"
WORK_BASE="${PROCHEIRO_LIVE_TMP:-${TMPDIR:-/tmp}}"
mkdir -p "$WORK_BASE"
WORK=$(mktemp -d "$WORK_BASE/procheiro-preview.XXXXXX")
SWAY_PID=0
FAKE_PID=0
PICKER_PID=0
cleanup() {
    [ "$PICKER_PID" != 0 ] && kill "$PICKER_PID" 2>/dev/null || true
    [ "$FAKE_PID" != 0 ] && kill "$FAKE_PID" 2>/dev/null || true
    [ "$SWAY_PID" != 0 ] && kill "$SWAY_PID" 2>/dev/null || true
    wait 2>/dev/null || true
    chmod -R u+w "$WORK" 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT

RUN="$WORK/run"
STATE="$WORK/state"
CONFIG="$WORK/config"
HOMEDIR="$WORK/home"
CACHE="$WORK/cache"
mkdir -p "$RUN/procheiro" "$STATE" "$CONFIG" "$HOMEDIR" "$CACHE"
chmod 700 "$RUN" "$RUN/procheiro" "$STATE" "$CONFIG" "$HOMEDIR" "$CACHE"

# Preserve the host Omarchy palette token files read-only inside the private state tree.
USER_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
THEME_DIR="$USER_STATE_HOME/omarchy/current/theme"
if [ -d "$THEME_DIR" ]; then
    mkdir -p "$STATE/omarchy/current/theme"
    for token_file in colors.toml shell.toml; do
        if [ -f "$THEME_DIR/$token_file" ]; then
            cp "$THEME_DIR/$token_file" "$STATE/omarchy/current/theme/$token_file"
            chmod 0444 "$STATE/omarchy/current/theme/$token_file"
        fi
    done
fi

if [ -z "$PROCHEIRO_BIN" ]; then
    PROCHEIRO_BIN="$WORK/procheiro"
    BLOOD_SRC="$BLOOD_SRC" BLOOD_CC="$BLOOD_CC" \
        PROCHEIRO_BUILD_TMP="${PROCHEIRO_BUILD_TMP:-$WORK}" \
        "$ROOT/procheiro/build.sh" -o "$PROCHEIRO_BIN" >/dev/null
fi
[ -x "$PROCHEIRO_BIN" ] || { echo "procheiro binary is not executable: $PROCHEIRO_BIN" >&2; exit 2; }

if [ "$HAS_SIZE" = 1 ] || [ "$HAS_WIDTH" = 1 ]; then
    OUTPUT_W="$PICKER_W"
    OUTPUT_H="$PICKER_H"
    X=0
    Y=0
else
    OUTPUT_W=1024
    OUTPUT_H=768
    X=$(((OUTPUT_W - PICKER_W) / 2))
    Y=$(((OUTPUT_H - PICKER_H) / 2))
fi
cat > "$WORK/sway.conf" <<EOF
output HEADLESS-1 {
  mode ${OUTPUT_W}x${OUTPUT_H}
  scale 1
  bg #4a5568 solid_color
}
EOF

unset DISPLAY HYPRLAND_INSTANCE_SIGNATURE DBUS_SESSION_BUS_ADDRESS WAYLAND_DISPLAY WAYLAND_SOCKET SWAYSOCK I3SOCK
export XDG_RUNTIME_DIR="$RUN"
# Keep Sway's Nix wrapper on its direct exec path so SWAY_PID is the compositor itself.
export DBUS_SESSION_BUS_ADDRESS="unix:path=$RUN/bus"
export XDG_STATE_HOME="$STATE"
export XDG_CONFIG_HOME="$CONFIG"
export HOME="$HOMEDIR"
export XDG_CACHE_HOME="$CACHE"
export XDG_CURRENT_DESKTOP=sway
export WLR_BACKENDS=headless
export WLR_RENDERER="${WLR_RENDERER:-pixman}"
export WLR_RENDERER_ALLOW_SOFTWARE="${WLR_RENDERER_ALLOW_SOFTWARE:-1}"
export WLR_HEADLESS_OUTPUTS=1
export WLR_LIBINPUT_NO_DEVICES=1

python3 "$ROOT/procheiro/harness/live_fake_daemon.py" "$RUN/procheiro/procheiro.sock" "$WORK/fake.log" >"$WORK/fake.out" 2>&1 &
FAKE_PID=$!
i=0
while [ ! -S "$RUN/procheiro/procheiro.sock" ] && [ "$i" -lt 50 ]; do
    sleep 0.1
    i=$((i + 1))
done
[ -S "$RUN/procheiro/procheiro.sock" ] || { cat "$WORK/fake.out" >&2; echo "fake daemon socket missing" >&2; exit 1; }

sway -c "$WORK/sway.conf" >"$WORK/sway.log" 2>&1 &
SWAY_PID=$!
WAYLAND_DISPLAY=""
READY=0
i=0
while [ "$i" -lt 50 ] && [ "$READY" = 0 ]; do
    for sock in "$RUN"/wayland-*; do
        if [ -S "$sock" ]; then
            WAYLAND_DISPLAY=$(basename "$sock")
            READY=1
            break
        fi
    done
    [ "$READY" = 1 ] || sleep 0.1
    i=$((i + 1))
done
if [ "$READY" != 1 ]; then
    cat "$WORK/sway.log" >&2
    echo "headless sway did not create a wayland socket" >&2
    exit 1
fi

export WAYLAND_DISPLAY
PROCHEIRO_PICKER_SIZE="${PICKER_W}x${PICKER_H}" PROCHEIRO_PICKER_TRACE=1 "$PROCHEIRO_BIN" >"$WORK/picker.out" 2>"$WORK/picker.err" &
PICKER_PID=$!
i=0
while [ "$i" -lt 60 ]; do
    grep -q 'picker: layer_shell=true' "$WORK/picker.err" 2>/dev/null && break
    kill -0 "$PICKER_PID" 2>/dev/null || break
    sleep 0.1
    i=$((i + 1))
done
if ! grep -q 'picker: layer_shell=true' "$WORK/picker.err" 2>/dev/null; then
    cat "$WORK/picker.err" >&2
    echo "picker did not open in headless sway" >&2
    exit 1
fi
if ! grep -Eq "picker: layer_shell=true theme=(fallback|omarchy) contrast_ok=true font_set=(geist|builtin) motion=(full|reduced|instant) rendered_pairs=ok logical_w=${PICKER_W} logical_h=${PICKER_H} physical_w=${PICKER_W} physical_h=${PICKER_H}" "$WORK/picker.err"; then
    cat "$WORK/picker.err" >&2
    echo "picker trace did not report font set, motion mode, or ${PICKER_W}x${PICKER_H} logical/physical size" >&2
    exit 1
fi
i=0
while [ "$i" -lt 50 ]; do
    grep -q '"search"' "$WORK/fake.log" 2>/dev/null && break
    kill -0 "$PICKER_PID" 2>/dev/null || break
    sleep 0.1
    i=$((i + 1))
done
grep -q '"search"' "$WORK/fake.log" 2>/dev/null || {
    cat "$WORK/picker.err" >&2
    echo "picker did not send an initial search request" >&2
    exit 1
}
sleep 0.2
kill -0 "$PICKER_PID" 2>/dev/null || {
    cat "$WORK/picker.err" >&2
    echo "picker exited before capture" >&2
    exit 1
}

if [ "$HAS_TYPE" = 1 ]; then
    before=$(grep -c '"search"' "$WORK/fake.log" 2>/dev/null || true)
    wtype -- "$TYPE_TEXT"
    after="$before"
    i=0
    while [ "$i" -lt 50 ]; do
        after=$(grep -c '"search"' "$WORK/fake.log" 2>/dev/null || true)
        [ "${after:-0}" -gt "${before:-0}" ] && break
        kill -0 "$PICKER_PID" 2>/dev/null || break
        sleep 0.1
        i=$((i + 1))
    done
    kill -0 "$PICKER_PID" 2>/dev/null || { echo "picker exited after typing" >&2; exit 1; }
    [ "${after:-0}" -gt "${before:-0}" ] || {
        cat "$WORK/picker.err" >&2
        echo "typing did not trigger a search request" >&2
        exit 1
    }
fi
if [ "$HAS_KEY" = 1 ]; then
    wtype -k "$KEY"
    sleep 0.3
    kill -0 "$PICKER_PID" 2>/dev/null || { echo "picker exited after key" >&2; exit 1; }
fi

grim -g "${X},${Y} ${PICKER_W}x${PICKER_H}" "$OUT"
kill -0 "$PICKER_PID" 2>/dev/null || { echo "picker exited during capture" >&2; exit 1; }
[ -s "$OUT" ] || { echo "screenshot failed writing $OUT" >&2; exit 1; }
echo "headless picker preview: $OUT"
