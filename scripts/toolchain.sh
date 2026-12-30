# Shared shell helpers for Procheiro toolchain scripts (sourced; expects ROOT).
# shellcheck shell=bash

if [ -z "${ROOT:-}" ]; then
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
fi

PROCHEIRO_BLOOD_VERSION="0.0.24"
PROCHEIRO_BLOOD_COMMIT="41b020de0f8213cccfbd1d538d937ca0eb4b9c1a"
PROCHEIRO_PKG_TREE_SHA256="8106adecdd00fa2a8a6da7fac5c4ae085b9d382f467e56200bf629ba06dba716"
PROCHEIRO_PKG_DIRS=(abi color gpu motion ui verify)

procheiro_resolve_executable() {
  local candidate="$1" label="$2" hint="${3:-}" resolved
  if [[ "$candidate" == */* ]]; then
    if [ ! -x "$candidate" ]; then
      printf '%s is not executable: %s%s\n' "$label" "$candidate" "$hint" >&2
      return 1
    fi
    printf '%s\n' "$candidate"
    return 0
  fi
  resolved="$(command -v "$candidate" 2>/dev/null || true)"
  if [ -z "$resolved" ]; then
    printf '%s not found: %s%s\n' "$label" "$candidate" "$hint" >&2
    return 1
  fi
  printf '%s\n' "$resolved"
}

procheiro_resolve_blood() {
  local resolved version_line tool_name="" version_token=""
  if [ -n "${PROCHEIRO_BLOOD:-}" ]; then
    resolved="$(procheiro_resolve_executable "$PROCHEIRO_BLOOD" "PROCHEIRO_BLOOD" "")" || return 1
  else
    resolved="$(procheiro_resolve_executable blood "Blood $PROCHEIRO_BLOOD_VERSION" \
      "; put blood $PROCHEIRO_BLOOD_VERSION on PATH or set PROCHEIRO_BLOOD.")" || return 1
  fi
  version_line="$("$resolved" --version 2>/dev/null | head -n 1 | tr -d '\r' || true)"
  read -r tool_name version_token _ <<< "$version_line" || true
  if [ "$tool_name" != "blood" ] || [ "$version_token" != "$PROCHEIRO_BLOOD_VERSION" ]; then
    printf 'Blood %s is required (found: %s); put Blood %s on PATH or set PROCHEIRO_BLOOD.\n' \
      "$PROCHEIRO_BLOOD_VERSION" "${version_line:-no version output}" "$PROCHEIRO_BLOOD_VERSION" >&2
    return 1
  fi
  BLOOD="$resolved"
  export BLOOD
}

procheiro_require_blood_cc() {
  local raw="${BLOOD_CC:-}" resolved
  if [ -z "$raw" ]; then
    printf 'BLOOD_CC is not set; set BLOOD_CC to a working C compiler command on PATH or an executable path.\n' >&2
    return 1
  fi
  resolved="$(procheiro_resolve_executable "$raw" "BLOOD_CC" \
    "; set BLOOD_CC to a working C compiler command on PATH or an executable path.")" || return 1
  if ! "$resolved" --version >/dev/null 2>&1; then
    printf 'BLOOD_CC is not a working compiler command: %s\n' "$raw" >&2
    return 1
  fi
  BLOOD_CC="$resolved"
  export BLOOD_CC
}

_procheiro_is_std_store() {
  local store="$1"
  [ -f "$store/sysroot.k2" ] && [ -d "$store/k2-std" ]
}

procheiro_ensure_std_store() {
  local blood_path store blood_dir
  if [ -z "${BLOOD:-}" ]; then
    printf 'Blood compiler is not resolved; call procheiro_resolve_blood first.\n' >&2
    return 1
  fi
  blood_path="$BLOOD"
  if command -v readlink >/dev/null 2>&1; then
    blood_path="$(readlink -f "$BLOOD" 2>/dev/null || printf '%s' "$BLOOD")"
  fi
  blood_dir="$(cd "$(dirname "$blood_path")" && pwd)"
  if [ -n "${BLOOD_STD_STORE:-}" ]; then
    store="$BLOOD_STD_STORE"
  elif _procheiro_is_std_store "$blood_dir/std-store"; then
    store="$blood_dir/std-store"
  elif _procheiro_is_std_store "$blood_dir/../share/blood/std-store"; then
    store="$blood_dir/../share/blood/std-store"
  else
    printf 'missing Blood %s std-store; install the complete Blood %s release or set BLOOD_STD_STORE.\n' \
      "$PROCHEIRO_BLOOD_VERSION" "$PROCHEIRO_BLOOD_VERSION" >&2
    return 1
  fi
  if ! _procheiro_is_std_store "$store"; then
    printf 'invalid Blood std-store at %s; expected sysroot.k2 and k2-std.\n' "$store" >&2
    return 1
  fi
  if [ -e "${ROOT:-.}/std" ]; then
    printf 'checkout-local std/ would shadow the sealed std-store; move or remove %s/std.\n' \
      "${ROOT:-.}" >&2
    return 1
  fi
  BLOOD_STD_STORE="$store"
  export BLOOD_STD_STORE
}

procheiro_sha256_tool() {
  if command -v sha256sum >/dev/null 2>&1; then
    printf 'sha256sum\n'
  elif command -v shasum >/dev/null 2>&1; then
    printf 'shasum\n'
  else
    printf 'sha256sum or shasum is required.\n' >&2
    return 1
  fi
}

# Deterministic SHA-256 over the sorted `<sha256>  <relpath>` manifest of regular files.
procheiro_tree_sha256() {
  local base="$1"
  shift
  (
    cd "$base" || exit 1
    if [ -n "$(LC_ALL=C find "$@" -type l -print -quit)" ]; then
      printf 'unexpected symlink in %s (%s); refusing to verify.\n' "$base" "$*" >&2
      exit 1
    fi
    local tool hasher
    tool="$(procheiro_sha256_tool)" || exit 1
    if [ "$tool" = "sha256sum" ]; then
      hasher=(sha256sum -b)
    else
      hasher=(shasum -a 256)
    fi
    LC_ALL=C find "$@" -type f | LC_ALL=C sort | tr '\n' '\0' \
      | xargs -0 "${hasher[@]}" \
      | tr -d '\r' \
      | sed 's/^\([0-9a-f]\{64\}\) [ *]/\1  /' \
      | "${hasher[@]}" \
      | awk '{print $1}'
  )
}

procheiro_rm_tree_writable() {
  local target="$1"
  if [ -e "$target" ] && [ ! -L "$target" ] && [ -d "$target" ]; then
    find -P "$target" -type d -exec chmod u+w {} + 2>/dev/null || true
  fi
  rm -rf "$target"
}

_procheiro_check_pkg_dirs() {
  local base="$1" pkg
  for pkg in "${PROCHEIRO_PKG_DIRS[@]}"; do
    if [ ! -d "$base/$pkg" ]; then
      printf 'missing Blood pkg/%s in %s.\n' "$pkg" "$base" >&2
      return 1
    fi
  done
}

_procheiro_stage_pkgs() {
  local stage="$1" src pkg git_url repo_dir
  rm -rf "$stage/pkg"
  mkdir -p "$stage/pkg"
  if [ -n "${PROCHEIRO_PKG_SRC:-}" ]; then
    src="$PROCHEIRO_PKG_SRC"
    _procheiro_check_pkg_dirs "$src" || return 1
    for pkg in "${PROCHEIRO_PKG_DIRS[@]}"; do
      cp -RP "$src/$pkg" "$stage/pkg/$pkg"
    done
    return 0
  fi
  if ! command -v git >/dev/null 2>&1; then
    printf 'git is required to fetch pinned Blood pkg/* and no PROCHEIRO_PKG_SRC was supplied.\n' >&2
    return 1
  fi
  git_url="${PROCHEIRO_BLOOD_GIT_URL:-https://github.com/anomalyco/blood.git}"
  repo_dir="$stage/git"
  mkdir -p "$repo_dir"
  printf 'bootstrap: fetching Blood pkg/* from %s (%s)...\n' \
    "$git_url" "${PROCHEIRO_BLOOD_COMMIT:0:10}" >&2
  git init -q --bare "$repo_dir"
  git -C "$repo_dir" config core.autocrlf false
  git -C "$repo_dir" remote add origin "$git_url"
  if ! GIT_TERMINAL_PROMPT=0 git -C "$repo_dir" -c credential.helper= \
    fetch -q --depth 1 --filter=blob:none --no-tags origin "$PROCHEIRO_BLOOD_COMMIT"; then
    printf 'failed to fetch Blood commit %s from %s.\n' "$PROCHEIRO_BLOOD_COMMIT" "$git_url" >&2
    return 1
  fi
  local paths=()
  for pkg in "${PROCHEIRO_PKG_DIRS[@]}"; do
    paths+=("pkg/$pkg")
  done
  GIT_TERMINAL_PROMPT=0 git -C "$repo_dir" -c credential.helper= \
    archive "$PROCHEIRO_BLOOD_COMMIT" "${paths[@]}" | tar -x -C "$stage"
  _procheiro_check_pkg_dirs "$stage/pkg" || return 1
}

_procheiro_check_pkg_root() {
  local base="$1" entry name allowed pkg
  (
    shopt -s nullglob dotglob
    for entry in "$base"/*; do
      name="${entry##*/}"
      case "$name" in
        .pkg-sha256|.pkg-revision)
          continue
          ;;
      esac
      allowed=false
      for pkg in "${PROCHEIRO_PKG_DIRS[@]}"; do
        if [ "$name" = "$pkg" ]; then
          allowed=true
          break
        fi
      done
      if [ "$allowed" != true ]; then
        return 1
      fi
    done
  )
}

procheiro_sync_pkgs() (
  set -euo pipefail
  stage=""
  cleanup() {
    if [ -n "$stage" ]; then
      procheiro_rm_tree_writable "$stage"
    fi
  }
  trap cleanup EXIT
  mkdir -p "$ROOT/.build"
  stage="$(mktemp -d "$ROOT/.build/packages.XXXXXX")"
  procheiro_rm_tree_writable "$ROOT/pkg"
  _procheiro_stage_pkgs "$stage"
  actual="$(procheiro_tree_sha256 "$stage/pkg" "${PROCHEIRO_PKG_DIRS[@]}")"
  if [ "$actual" != "$PROCHEIRO_PKG_TREE_SHA256" ]; then
    printf 'pkg tree SHA-256 mismatch (expected %s, got %s); refusing to sync.\n' \
      "$PROCHEIRO_PKG_TREE_SHA256" "$actual" >&2
    exit 1
  fi
  printf '%s\n' "$actual" > "$stage/pkg/.pkg-sha256"
  printf '%s\n' "$PROCHEIRO_BLOOD_COMMIT" > "$stage/pkg/.pkg-revision"
  mv "$stage/pkg" "$ROOT/pkg"
  printf 'bootstrap: synced Blood pkg snapshot (%s) into %s\n' \
    "${PROCHEIRO_BLOOD_COMMIT:0:10}" "$ROOT/pkg" >&2
)

procheiro_pkgs_current() {
  local pkg_root="$ROOT/pkg" actual
  [ -d "$pkg_root" ] && [ ! -L "$pkg_root" ] || return 1
  _procheiro_check_pkg_dirs "$pkg_root" >/dev/null 2>&1 || return 1
  _procheiro_check_pkg_root "$pkg_root" || return 1
  [ -f "$pkg_root/.pkg-sha256" ] && [ ! -L "$pkg_root/.pkg-sha256" ] || return 1
  [ -f "$pkg_root/.pkg-revision" ] && [ ! -L "$pkg_root/.pkg-revision" ] || return 1
  [ "$(cat "$pkg_root/.pkg-sha256" 2>/dev/null)" = "$PROCHEIRO_PKG_TREE_SHA256" ] || return 1
  [ "$(cat "$pkg_root/.pkg-revision" 2>/dev/null)" = "$PROCHEIRO_BLOOD_COMMIT" ] || return 1
  actual="$(procheiro_tree_sha256 "$pkg_root" "${PROCHEIRO_PKG_DIRS[@]}" 2>/dev/null)" || return 1
  [ "$actual" = "$PROCHEIRO_PKG_TREE_SHA256" ]
}

procheiro_ensure_pkgs() {
  if procheiro_pkgs_current; then
    printf 'bootstrap: Blood pkg snapshot already synced (%s) in %s\n' \
      "${PROCHEIRO_BLOOD_COMMIT:0:10}" "$ROOT/pkg" >&2
    return 0
  fi
  procheiro_sync_pkgs
}
