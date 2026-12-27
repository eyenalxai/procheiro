#!/bin/sh
# Safe verification front door for Procheiro.
#
# Usage: procheiro/verify.sh [COMMAND] [ARGS...]
#   check (default)       run core and procheiro check/test/lint without a window
#   build [ARGS...]       build the single binary via build.sh
#   gallery [-o DIR]      render every capture in picker/gallery_manifest.tsv headlessly
#   headless              run the isolated Wayland shim harnesses
#   preview [ARGS...]     capture the picker in isolated headless Sway
#   live [ARGS...]        live Hyprland picker smoke (opens a visible layer)
#   acceptance [ARGS...]  live end-to-end acceptance (uses the real clipboard)
#
# Commands other than live/acceptance never open the live Hyprland session or
# touch the live clipboard. Inside the Nix dev shell, `nix develop` provides
# BLOOD_SRC, BLOOD_CC, the package cache, and headless tools. Outside Nix, set
# BLOOD_SRC and BLOOD_CC as documented for build.sh.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$ROOT/.." && pwd)
GALLERY_MANIFEST="$ROOT/picker/gallery_manifest.tsv"
. "$ROOT/harness/gallery_manifest.sh"

usage() {
    cat >&2 <<'EOF'
usage: procheiro/verify.sh [check|build|gallery|headless|preview|live|acceptance] [args]
  check (default)       run core and procheiro check/test/lint without a window
  build [ARGS...]       build the single binary via build.sh
  gallery [-o DIR]      render every capture in picker/gallery_manifest.tsv headlessly
  headless              run the isolated Wayland shim harnesses
  preview [ARGS...]     capture the picker in isolated headless Sway
  live [ARGS...]        live Hyprland picker smoke (opens a visible layer)
  acceptance [ARGS...]  live end-to-end acceptance (uses the real clipboard)
EOF
}

CMD="${1:-check}"
if [ $# -gt 0 ]; then
    shift
fi

case "$CMD" in
    -h|--help|help)
        usage
        exit 0
        ;;
    check)
        [ $# -eq 0 ] || { echo "check accepts no arguments" >&2; exit 2; }
        command -v blood >/dev/null 2>&1 || { echo "missing blood on PATH (run inside 'nix develop')" >&2; exit 2; }
        WORK_BASE="${PROCHEIRO_BUILD_TMP:-${TMPDIR:-/tmp}}"
        mkdir -p "$WORK_BASE"
        WORK=$(mktemp -d "$WORK_BASE/procheiro-verify.XXXXXX")
        cleanup() {
            chmod -R u+w "$WORK" 2>/dev/null || true
            rm -rf "$WORK"
        }
        trap cleanup EXIT
        echo "== core checks: procheiro-core"
        (
            cd "$REPO_ROOT"
            blood check
            blood test
            blood lint
        )
        echo "== package checks: procheiro"
        PROCHEIRO_BUILD_TMP="$WORK" "$ROOT/build.sh" --check
        echo "verify ok: core and procheiro checks"
        ;;
    build)
        exec "$ROOT/build.sh" "$@"
        ;;
    gallery)
        out=""
        if [ $# -gt 0 ]; then
            if [ "$1" = "-o" ] && [ $# -eq 2 ]; then
                out="$2"
                shift 2
            else
                echo "usage: $0 gallery [-o DIR]" >&2
                exit 2
            fi
        fi
        manifest_validate || exit 1
        gallery_out="$REPO_ROOT/bin/ui-gallery"
        if [ -n "$out" ]; then
            gallery_out="$out"
            case "$gallery_out" in
                /*) ;;
                *) gallery_out="$PWD/$gallery_out" ;;
            esac
        fi
        PROCHEIRO_GALLERY_OUT="$gallery_out" "$ROOT/build.sh" --gallery
        gallery_verify_output "$gallery_out" || exit 1
        exit 0
        ;;
    headless)
        [ $# -eq 0 ] || { echo "headless accepts no arguments" >&2; exit 2; }
        "$ROOT/harness/run_fake_compositor.sh"
        "$ROOT/harness/run_headless.sh"
        echo "verify ok: headless harnesses"
        ;;
    preview)
        exec "$ROOT/harness/headless_picker_preview.sh" "$@"
        ;;
    live)
        exec "$ROOT/harness/live_smoke.sh" "$@"
        ;;
    acceptance)
        exec "$REPO_ROOT/scripts/acceptance.sh" "$@"
        ;;
    *)
        echo "unknown command: $CMD" >&2
        usage
        exit 2
        ;;
esac
