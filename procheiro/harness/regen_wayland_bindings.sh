#!/bin/sh
# Regenerate Wayland protocol bindings and Blood shim constants.
# shim.h is the single source of truth for shim event/kind/protocol constants;
# wayland_constants.blood is generated from it in procheiro/daemon/.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT/daemon"

command -v wayland-scanner >/dev/null 2>&1 || {
    echo "wayland-scanner is required to regenerate Wayland bindings" >&2
    exit 1
}

wayland-scanner client-header protocols/ext-data-control-v1.xml ext-data-control-v1-client-protocol.h
wayland-scanner private-code protocols/ext-data-control-v1.xml ext-data-control-v1-protocol.c
wayland-scanner client-header protocols/wlr-data-control-unstable-v1.xml wlr-data-control-unstable-v1-client-protocol.h
wayland-scanner private-code protocols/wlr-data-control-unstable-v1.xml wlr-data-control-unstable-v1-protocol.c

{
    printf '%s\n' '/// Generated from shim.h by harness/regen_wayland_bindings.sh; do not edit.'
    printf '%s\n' 'namespace procheiro.daemon.wayland'
    printf '\n'
    awk '
        match($0, /^[ \t]*PROCH_WL_([A-Z0-9_]+)[ \t]*=[ \t]*([0-9-]+),/, m) {
            printf "pub const %s: i32 = %si32\n", m[1], m[2]
        }
    ' shim.h
} > wayland_constants.blood
