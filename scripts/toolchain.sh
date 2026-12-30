# Shared shell helpers for Procheiro toolchain scripts (sourced; expects ROOT).
# shellcheck shell=bash

if [ -z "${ROOT:-}" ]; then
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi

PROCHEIRO_BLOOD_VERSION="0.0.24"
PROCHEIRO_BLOOD_TAG="v0.0.24"
PROCHEIRO_BLOOD_COMMIT="41b020de0f8213cccfbd1d538d937ca0eb4b9c1a"
PROCHEIRO_PKG_TREE_SHA256="8106adecdd00fa2a8a6da7fac5c4ae085b9d382f467e56200bf629ba06dba716"
declare -A PROCHEIRO_BLOOD_ARCHIVES=(
  [linux-x86_64]="blood-$PROCHEIRO_BLOOD_VERSION-linux-x86_64.tar.gz"
  [linux-arm64]="blood-$PROCHEIRO_BLOOD_VERSION-linux-arm64.tar.gz"
)
declare -A PROCHEIRO_BLOOD_TAR_SHA256S=(
  [linux-x86_64]="e17a873659d8efbc8b772a50fdfda5d4caa34918f03d69b7bbc519028aceda94"
  [linux-arm64]="668b100fa33ad18a6ecd06977bf758c0c24eccdcdf2ea8f813d37d83c7f483d9"
)
declare -A PROCHEIRO_BLOOD_BIN_SHA256S=(
  [linux-x86_64]="d3a0e24a5fc91c127fc4adf8ea4be7aa233795ffec217e6ed886522de62c35c9"
  [linux-arm64]="3b854a36af2fb5753087a863c77e6f8cd8e9a570fa118adf60a0b7eee3bc21bf"
)
declare -A PROCHEIRO_BLOOD_DEV_BIN_SHA256S=(
  [linux-x86_64]="9b9dc90ab3ed5a731c038ab279f2cb5755e2a60cd4608e9e15a3c40f0bceb986"
  [linux-arm64]="e60710344c232ed2ad5ffd71637ca02300d41ebdfa1c602cef57f1868f27830e"
)
PROCHEIRO_PKG_DIRS=(abi color gpu motion ui verify)
PROCHEIRO_PC_PACKAGES=(wayland-client xkbcommon xcb freetype2 harfbuzz fontconfig)
PROCHEIRO_WGPU_VERSION="29.0.1.1"

procheiro_host_platform() {
  case "$(uname -s)/$(uname -m)" in
    Linux/x86_64) printf 'linux-x86_64\n' ;;
    Linux/aarch64|Linux/arm64) printf 'linux-arm64\n' ;;
    *)
      printf 'unsupported host %s/%s; Procheiro supports Linux x86_64 and aarch64.\n' \
        "$(uname -s)" "$(uname -m)" >&2
      return 1
      ;;
  esac
}

_procheiro_platform_value() {
  local table_name="$1" platform="$2" value
  local -n table="$table_name"
  value="${table[$platform]:-}"
  if [ -z "$value" ]; then
    printf 'unsupported platform %s; expected linux-x86_64 or linux-arm64.\n' "$platform" >&2
    return 1
  fi
  printf '%s\n' "$value"
}

procheiro_archive_name() {
  _procheiro_platform_value PROCHEIRO_BLOOD_ARCHIVES "$1"
}

procheiro_archive_sha256() {
  _procheiro_platform_value PROCHEIRO_BLOOD_TAR_SHA256S "$1"
}

procheiro_blood_bin_sha256() {
  _procheiro_platform_value PROCHEIRO_BLOOD_BIN_SHA256S "$1"
}

procheiro_blood_dev_bin_sha256() {
  _procheiro_platform_value PROCHEIRO_BLOOD_DEV_BIN_SHA256S "$1"
}

procheiro_resolve_blood() {
  local candidate
  if [ -n "${PROCHEIRO_BLOOD:-}" ]; then
    candidate="$PROCHEIRO_BLOOD"
    if [ ! -x "$candidate" ]; then
      printf 'PROCHEIRO_BLOOD is not executable: %s\n' "$candidate" >&2
      return 1
    fi
  else
    candidate="$ROOT/.toolchain/$PROCHEIRO_BLOOD_VERSION/blood"
    if [ ! -x "$candidate" ]; then
      printf 'missing Blood %s; run ./scripts/install-toolchain.sh or set PROCHEIRO_BLOOD.\n' \
        "$PROCHEIRO_BLOOD_VERSION" >&2
      return 1
    fi
  fi
  BLOOD="$candidate"
  export BLOOD
}

procheiro_shell_quote() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

procheiro_clang_major_version() {
  local version
  version="$("$1" -dumpversion 2>/dev/null | head -n 1 | tr -d '\r')" || true
  printf '%s\n' "${version%%.*}"
}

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

procheiro_check_clang() {
  local candidate="$1" resolved major
  resolved="$(procheiro_resolve_executable "$candidate" "Clang" \
    "; install Clang 19+ or set PROCHEIRO_CLANG.")" || return 1
  major="$(procheiro_clang_major_version "$resolved")"
  case "$major" in
    ''|*[!0-9]*)
      printf 'cannot determine Clang version for %s; install Clang 19+ or set PROCHEIRO_CLANG.\n' \
        "$resolved" >&2
      return 1
      ;;
  esac
  if [ "$major" -lt 19 ]; then
    printf 'Clang 19+ is required (found Clang %s at %s); install Clang 19+ or set PROCHEIRO_CLANG.\n' \
      "$major" "$resolved" >&2
    return 1
  fi
  printf '%s\n' "$resolved"
}

procheiro_pick_clang() {
  local candidate resolved
  if [ -n "${PROCHEIRO_CLANG:-}" ]; then
    procheiro_check_clang "$PROCHEIRO_CLANG"
    return $?
  fi
  for candidate in clang clang-25 clang-24 clang-23 clang-22 clang-21 clang-20 clang-19; do
    if resolved="$(procheiro_check_clang "$candidate" 2>/dev/null)"; then
      printf '%s\n' "$resolved"
      return 0
    fi
  done
  printf 'Clang 19+ is required to build the UI; install Clang 19+ or set PROCHEIRO_CLANG.\n' >&2
  return 1
}

procheiro_pkg_config_path() {
  procheiro_resolve_executable "${PKG_CONFIG:-pkg-config}" "pkg-config" \
    "; install pkg-config or set PKG_CONFIG."
}

procheiro_validate_compiler_wrapper() {
  procheiro_resolve_executable "$1" "BLOOD_CC" "" >/dev/null
}

_procheiro_add_unique_word() {
  local current="$1" word="$2"
  case " $current " in
    *" $word "*) printf '%s' "$current" ;;
    *) printf '%s %s' "$current" "$word" ;;
  esac
}

procheiro_check_wgpu_version() {
  local real_cc="$1" wgpu_include="$2" wgpu_lib="$3" wgpu_prefix="$4"
  local expected_major="${PROCHEIRO_WGPU_VERSION%%.*}" version major probe_dir probe_c probe_bin
  probe_dir="$(mktemp -d "${TMPDIR:-/tmp}/procheiro-wgpu.XXXXXX")" || return 1
  probe_c="$probe_dir/probe.c"
  probe_bin="$probe_dir/probe"
  cat > "$probe_c" <<'EOF'
#include <stdio.h>
#include <webgpu/webgpu.h>
#include <webgpu/wgpu.h>
int main(void) {
  printf("%u\n", (unsigned)wgpuGetVersion());
  return 0;
}
EOF
  if ! "$real_cc" -I"$wgpu_include" "$probe_c" -L"$wgpu_lib" -lwgpu_native \
    -Wl,-rpath,"$wgpu_lib" -o "$probe_bin" >/dev/null 2>&1; then
    printf 'failed to check wgpu-native version against %s; install matching wgpu-native v%s headers and library or set WGPU_NATIVE_PREFIX.\n' \
      "$wgpu_prefix" "$expected_major" >&2
    rm -rf "$probe_dir"
    return 1
  fi
  if ! version="$("$probe_bin" 2>/dev/null)"; then
    printf 'failed to run the wgpu-native version check built from %s; set WGPU_NATIVE_PREFIX to a wgpu-native v%s prefix.\n' \
      "$wgpu_prefix" "$expected_major" >&2
    rm -rf "$probe_dir"
    return 1
  fi
  rm -rf "$probe_dir"
  case "$version" in
    ''|*[!0-9]*)
      printf 'could not read the wgpu-native version from %s; set WGPU_NATIVE_PREFIX to a wgpu-native v%s prefix.\n' \
        "$wgpu_prefix" "$expected_major" >&2
      return 1
      ;;
  esac
  major=$((version >> 24))
  if [ "$major" -ne "$expected_major" ]; then
    printf 'wgpu-native v%s is required (found major version %s at %s); set WGPU_NATIVE_PREFIX to a wgpu-native v%s prefix.\n' \
      "$expected_major" "$major" "$wgpu_prefix" "$expected_major" >&2
    return 1
  fi
}

# Configure BLOOD_CC for a host build. A caller-provided BLOOD_CC is used as-is;
# otherwise resolve the host Clang and UI/Vulkan/wgpu-native dependencies and
# generate .build/wgpu-cc from their include and library paths.
procheiro_setup_wgpu_cc() {
  local real_cc pc pkg missing=() cflags="" libdirs="" lib_flags="" rpath_flags="" token dir
  local wgpu_prefix wgpu_include wgpu_lib vulkan_libdir wrapper tmp
  if [ -n "${BLOOD_CC:-}" ]; then
    procheiro_validate_compiler_wrapper "$BLOOD_CC" || return 1
    export BLOOD_CC
    return 0
  fi

  real_cc="$(procheiro_pick_clang)" || return 1
  pc="$(procheiro_pkg_config_path)" || return 1

  wgpu_prefix="${WGPU_NATIVE_PREFIX:-}"
  if [ -z "$wgpu_prefix" ]; then
    for dir in /usr/local /usr "${HOME:-/nonexistent}/.local" "${HOME:-/nonexistent}/.local/wgpu-native"; do
      if [ -f "$dir/include/webgpu/webgpu.h" ] && [ -f "$dir/include/webgpu/wgpu.h" ]; then
        wgpu_prefix="$dir"
        break
      fi
    done
  fi
  if [ -z "$wgpu_prefix" ]; then
    printf 'wgpu-native v29 headers not found; install it under /usr/local or set WGPU_NATIVE_PREFIX.\n' >&2
    return 1
  fi
  wgpu_include="$wgpu_prefix/include"
  if [ ! -f "$wgpu_include/webgpu/webgpu.h" ] || [ ! -f "$wgpu_include/webgpu/wgpu.h" ]; then
    printf 'wgpu-native headers not found in %s/webgpu; set WGPU_NATIVE_PREFIX to a wgpu-native v29 prefix.\n' \
      "$wgpu_include" >&2
    return 1
  fi
  wgpu_lib=""
  for dir in "$wgpu_prefix/lib" "$wgpu_prefix/lib64"; do
    if [ -e "$dir/libwgpu_native.so" ] || [ -e "$dir/libwgpu_native.a" ]; then
      wgpu_lib="$dir"
      break
    fi
  done
  if [ -z "$wgpu_lib" ]; then
    printf 'wgpu-native library not found in %s/lib or %s/lib64; set WGPU_NATIVE_PREFIX to a wgpu-native v29 prefix.\n' \
      "$wgpu_prefix" "$wgpu_prefix" >&2
    return 1
  fi
  procheiro_check_wgpu_version "$real_cc" "$wgpu_include" "$wgpu_lib" "$wgpu_prefix" || return 1

  vulkan_libdir="${PROCHEIRO_VULKAN_DIR:-}"
  if [ -z "$vulkan_libdir" ]; then
    if "$pc" --exists vulkan 2>/dev/null; then
      vulkan_libdir="$("$pc" --variable=libdir vulkan 2>/dev/null || true)"
      if [ -z "$vulkan_libdir" ]; then
        for token in $("$pc" --libs-only-L vulkan 2>/dev/null || true); do
          case "$token" in -L*) vulkan_libdir="${token#-L}" ;; esac
        done
      fi
    fi
  fi
  if [ -z "$vulkan_libdir" ]; then
    for dir in /usr/local/lib /usr/lib /lib /usr/lib/x86_64-linux-gnu /lib/x86_64-linux-gnu \
      /usr/lib/aarch64-linux-gnu /lib/aarch64-linux-gnu; do
      if [ -e "$dir/libvulkan.so.1" ] || [ -e "$dir/libvulkan.so" ]; then
        vulkan_libdir="$dir"
        break
      fi
    done
  fi
  if [ -z "$vulkan_libdir" ]; then
    printf 'Vulkan loader not found (libvulkan.so.1); install it or set PROCHEIRO_VULKAN_DIR.\n' >&2
    return 1
  fi
  if [ ! -e "$vulkan_libdir/libvulkan.so.1" ] && [ ! -e "$vulkan_libdir/libvulkan.so" ]; then
    printf 'Vulkan loader not found in %s; set PROCHEIRO_VULKAN_DIR to the directory containing libvulkan.so.1.\n' \
      "$vulkan_libdir" >&2
    return 1
  fi

  for pkg in "${PROCHEIRO_PC_PACKAGES[@]}"; do
    if ! "$pc" --exists "$pkg" 2>/dev/null; then
      missing+=("$pkg")
    fi
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    printf 'missing host development packages: %s; install the Wayland, XCB, xkbcommon, FreeType, HarfBuzz, and Fontconfig development packages or set PKG_CONFIG.\n' \
      "${missing[*]}" >&2
    return 1
  fi

  local -a pc_pkgs=("${PROCHEIRO_PC_PACKAGES[@]}")
  if "$pc" --exists xcb-randr 2>/dev/null; then
    pc_pkgs+=(xcb-randr)
  fi
  for pkg in "${pc_pkgs[@]}"; do
    for token in $("$pc" --cflags "$pkg" 2>/dev/null || true); do
      cflags="$(_procheiro_add_unique_word "$cflags" "$token")"
    done
    for token in $("$pc" --libs-only-L "$pkg" 2>/dev/null || true); do
      case "$token" in
        -L*)
          dir="${token#-L}"
          libdirs="$(_procheiro_add_unique_word "$libdirs" "$dir")"
          ;;
      esac
    done
  done
  libdirs="$(_procheiro_add_unique_word "$libdirs" "$wgpu_lib")"
  libdirs="$(_procheiro_add_unique_word "$libdirs" "$vulkan_libdir")"
  for dir in $libdirs; do
    lib_flags="${lib_flags:+$lib_flags }-L$dir"
    rpath_flags="${rpath_flags:+$rpath_flags }-Wl,-rpath,$dir"
  done
  cflags="${cflags# }"

  mkdir -p "$ROOT/.build"
  wrapper="$ROOT/.build/wgpu-cc"
  tmp="$wrapper.tmp.$$"
  {
    printf '#!/bin/sh\n'
    printf 'set -eu\n'
    printf 'REAL_CC=%s\n' "$(procheiro_shell_quote "$real_cc")"
    printf 'case "${1:-}" in\n'
    printf '  --version|-dump*|-print-*) exec "$REAL_CC" "$@" ;;\n'
    printf 'esac\n'
    printf 'exec "$REAL_CC" \\\n'
    printf '  -DUI_LINUX_HAS_SHELL=1 -DUI_LINUX_HAS_TEXT=1 -DUI_LINUX_HAS_WGPU=1 \\\n'
    printf '  -isystem %s \\\n' "$(procheiro_shell_quote "$wgpu_include")"
    if [ -n "$cflags" ]; then
      printf '  %s \\\n' "$cflags"
    fi
    if [ -n "$lib_flags" ]; then
      printf '  %s \\\n' "$lib_flags"
    fi
    if [ -n "$rpath_flags" ]; then
      printf '  %s \\\n' "$rpath_flags"
    fi
    printf '  "$@"\n'
  } > "$tmp"
  chmod 0755 "$tmp"
  mv -f "$tmp" "$wrapper"
  BLOOD_CC="$wrapper"
  export BLOOD_CC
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

procheiro_sha256_file() {
  local file="$1" tool
  tool="$(procheiro_sha256_tool)" || return 1
  if [ "$tool" = "sha256sum" ]; then
    sha256sum "$file" | cut -d' ' -f1
  else
    shasum -a 256 "$file" | cut -d' ' -f1
  fi
}

procheiro_verify_sha256() {
  local label="$1" expected="$2" file="$3" actual
  if [ ! -f "$file" ]; then
    printf '%s: missing file %s\n' "$label" "$file" >&2
    return 1
  fi
  actual="$(procheiro_sha256_file "$file")" || return 1
  if [ "$actual" != "$expected" ]; then
    printf '%s: SHA-256 mismatch for %s (expected %s, got %s).\n' \
      "$label" "$file" "$expected" "$actual" >&2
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

PROCHEIRO_PKG_MANIFESTS=(
  abi/package.blood
  color/package.blood
  gpu/package.blood
  motion/package.blood
  ui/package.blood
  ui/authority/package.blood
  ui/doc/package.blood
  ui/handoff/package.blood
  ui/render_plan/package.blood
  ui/tokens/package.blood
  verify/package.blood
)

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

procheiro_sync_pkgs() (
  set -euo pipefail
  stage=""
  cleanup() {
    if [ -n "$stage" ]; then
      procheiro_rm_tree_writable "$stage"
    fi
  }
  trap cleanup EXIT
  mkdir -p "$ROOT/.toolchain"
  stage="$(mktemp -d "$ROOT/.toolchain/packages.XXXXXX")"
  _procheiro_stage_pkgs "$stage"
  actual="$(procheiro_tree_sha256 "$stage/pkg" "${PROCHEIRO_PKG_DIRS[@]}")"
  if [ "$actual" != "$PROCHEIRO_PKG_TREE_SHA256" ]; then
    printf 'pkg tree SHA-256 mismatch (expected %s, got %s); refusing to sync.\n' \
      "$PROCHEIRO_PKG_TREE_SHA256" "$actual" >&2
    exit 1
  fi
  for manifest in "${PROCHEIRO_PKG_MANIFESTS[@]}"; do
    if [ ! -f "$stage/pkg/$manifest" ]; then
      printf 'synced Blood pkg tree is missing %s.\n' "$manifest" >&2
      exit 1
    fi
  done
  printf '%s\n' "$actual" > "$stage/pkg/.pkg-sha256"
  printf '%s\n' "$PROCHEIRO_BLOOD_COMMIT" > "$stage/pkg/.pkg-revision"
  procheiro_rm_tree_writable "$ROOT/pkg"
  mv "$stage/pkg" "$ROOT/pkg"
  printf 'bootstrap: synced Blood pkg snapshot (%s) into %s\n' \
    "${PROCHEIRO_BLOOD_COMMIT:0:10}" "$ROOT/pkg" >&2
)

procheiro_pkgs_current() {
  local actual
  _procheiro_check_pkg_dirs "$ROOT/pkg" >/dev/null 2>&1 || return 1
  actual="$(procheiro_tree_sha256 "$ROOT/pkg" "${PROCHEIRO_PKG_DIRS[@]}" 2>/dev/null)" || return 1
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

procheiro_ensure_std_store() {
  local blood_dir store
  if [ -z "${BLOOD:-}" ]; then
    printf 'Blood compiler is not resolved; call procheiro_resolve_blood first.\n' >&2
    return 1
  fi
  blood_dir="$(cd "$(dirname "$BLOOD")" && pwd)"
  if [ -n "${BLOOD_STD_STORE:-}" ]; then
    store="$BLOOD_STD_STORE"
  elif [ -f "$blood_dir/std-store/sysroot.k2" ] && [ -d "$blood_dir/std-store/k2-std" ]; then
    store="$blood_dir/std-store"
  elif [ -f "$blood_dir/../share/blood/std-store/sysroot.k2" ] && [ -d "$blood_dir/../share/blood/std-store/k2-std" ]; then
    store="$blood_dir/../share/blood/std-store"
  else
    printf 'missing Blood %s std-store; run ./scripts/install-toolchain.sh or set BLOOD_STD_STORE.\n' \
      "$PROCHEIRO_BLOOD_VERSION" >&2
    return 1
  fi
  if [ ! -f "$store/sysroot.k2" ] || [ ! -d "$store/k2-std" ]; then
    printf 'invalid Blood std-store at %s; expected sysroot.k2 and k2-std.\n' "$store" >&2
    return 1
  fi
  if [ -e "${ROOT:-.}/std" ]; then
    printf 'checkout-local std/ would shadow the pinned sealed std-store; move or remove %s/std.\n' \
      "${ROOT:-.}" >&2
    return 1
  fi
  BLOOD_STD_STORE="$store"
  export BLOOD_STD_STORE
}
