#!/bin/sh
# Render deterministic Procheiro picker states offscreen to PNGs: one per capture
# in procheiro/picker/gallery_manifest.tsv at its requested logical size and scale.
# Delegates to build.sh --gallery, which uses the isolated Blood workspace
# recipe and never creates a Wayland/X11 surface or a visible window.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
exec "$ROOT/procheiro/build.sh" --gallery
