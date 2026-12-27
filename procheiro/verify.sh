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
MANIFEST="$ROOT/picker/gallery_manifest.tsv"

manifest_validate() {
    MANIFEST_COUNT=0
    [ -f "$MANIFEST" ] || { echo "gallery manifest missing: $MANIFEST" >&2; return 1; }
    while IFS=' ' read -r _name _w _h _scale _fixture _extra; do
        case "$_name" in
            ''|'#'*) continue ;;
        esac
        if [ -z "$_fixture" ] || [ -n "$_extra" ]; then
            echo "gallery manifest malformed entry: $_name $_w $_h $_scale $_fixture $_extra" >&2
            return 1
        fi
        case "$_w" in ''|*[!0-9]*) echo "gallery manifest invalid width for $_name: $_w" >&2; return 1 ;; esac
        case "$_h" in ''|*[!0-9]*) echo "gallery manifest invalid height for $_name: $_h" >&2; return 1 ;; esac
        [ "$_w" -gt 0 ] 2>/dev/null || { echo "gallery manifest width must be positive for $_name" >&2; return 1; }
        [ "$_h" -gt 0 ] 2>/dev/null || { echo "gallery manifest height must be positive for $_name" >&2; return 1; }
        case "$_scale" in
            1|2) ;;
            *) echo "gallery manifest invalid scale for $_name: $_scale" >&2; return 1 ;;
        esac
        MANIFEST_COUNT=$((MANIFEST_COUNT + 1))
    done < "$MANIFEST"
    [ "$MANIFEST_COUNT" -gt 0 ] || { echo "gallery manifest has no captures: $MANIFEST" >&2; return 1; }
    return 0
}

png_dimensions() {
    _png="$1"
    [ -f "$_png" ] || return 1
    _sig=$(od -An -tx1 -N8 "$_png" 2>/dev/null | tr -d ' \n')
    [ "$_sig" = "89504e470d0a1a0a" ] || return 1
    set -- $(od -An -tu1 -j16 -N8 "$_png" 2>/dev/null)
    [ $# -eq 8 ] || return 1
    PNG_W=$(( ((($1 * 256 + $2) * 256 + $3) * 256 + $4) ))
    PNG_H=$(( ((($5 * 256 + $6) * 256 + $7) * 256 + $8) ))
    return 0
}

gallery_verify_output() {
    _out="$1"
    [ -d "$_out" ] || { echo "gallery output directory missing: $_out" >&2; return 1; }
    _count=0
    for _png in "$_out"/*.png; do
        [ -e "$_png" ] || continue
        _count=$((_count + 1))
    done
    if [ "$_count" -ne "$MANIFEST_COUNT" ]; then
        echo "gallery produced $_count PNGs, expected $MANIFEST_COUNT from manifest" >&2
        return 1
    fi
    _seen=0
    while IFS=' ' read -r _name _w _h _scale _fixture _extra; do
        case "$_name" in
            ''|'#'*) continue ;;
        esac
        _png="$_out/$_name.png"
        if [ ! -f "$_png" ]; then
            echo "gallery missing manifest capture: $_name ($_png)" >&2
            return 1
        fi
        if ! png_dimensions "$_png"; then
            echo "gallery capture $_name is not a readable PNG: $_png" >&2
            return 1
        fi
        _expected_w=$((_w * _scale))
        _expected_h=$((_h * _scale))
        if [ "$PNG_W" -ne "$_expected_w" ] || [ "$PNG_H" -ne "$_expected_h" ]; then
            echo "gallery capture $_name is ${PNG_W}x${PNG_H}, expected ${_expected_w}x${_expected_h} for ${_w}x${_h} Scale${_scale}x" >&2
            return 1
        fi
        _seen=$((_seen + 1))
    done < "$MANIFEST"
    if [ "$_seen" -ne "$MANIFEST_COUNT" ]; then
        echo "gallery manifest changed during render: verified $_seen of $MANIFEST_COUNT captures" >&2
        return 1
    fi
    return 0
}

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
