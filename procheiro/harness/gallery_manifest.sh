#!/bin/sh
# Shared gallery manifest validation and PNG output verification for the
# procheiro build and verify front doors. Callers set GALLERY_MANIFEST to the
# manifest path before sourcing this file.

manifest_validate() {
    MANIFEST_COUNT=0
    [ -f "$GALLERY_MANIFEST" ] || { echo "gallery manifest missing: $GALLERY_MANIFEST" >&2; return 1; }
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
    done < "$GALLERY_MANIFEST"
    [ "$MANIFEST_COUNT" -gt 0 ] || { echo "gallery manifest has no captures: $GALLERY_MANIFEST" >&2; return 1; }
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
    done < "$GALLERY_MANIFEST"
    if [ "$_seen" -ne "$MANIFEST_COUNT" ]; then
        echo "gallery manifest changed during render: verified $_seen of $MANIFEST_COUNT captures" >&2
        return 1
    fi
    return 0
}
