#!/bin/sh
# Regenerate the checked-in C Wayland protocol bindings used by the fake
# compositor harness. The daemon's Blood FFI builds its own interface tables
# through `procheiro-wayland`; `wayland_constants.blood` is maintained by hand.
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
