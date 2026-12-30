#!/usr/bin/env bash
# Script-level checks for the repository toolchain scripts.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOLCHAIN_SH="$ROOT/scripts/toolchain.sh"
INSTALL_TOOLCHAIN="$ROOT/scripts/install-toolchain.sh"
BOOTSTRAP="$ROOT/scripts/bootstrap.sh"
# shellcheck source=scripts/toolchain.sh
. "$TOOLCHAIN_SH"
export FAKE_PC_PACKAGES="${PROCHEIRO_PC_PACKAGES[*]}"
TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/procheiro-scripts.XXXXXX")"

cleanup() {
  chmod -R u+w "$TMP_ROOT" 2>/dev/null || true
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

failures=0

pass() {
  printf 'ok: %s\n' "$1"
}

fail() {
  printf 'not ok: %s\n' "$1" >&2
  failures=$((failures + 1))
}

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    pass "$label"
  else
    fail "$label: expected '$expected', got '$actual'"
  fi
}

assert_contains() {
  local label="$1" haystack="$2" needle="$3"
  case "$haystack" in
    *"$needle"*) pass "$label" ;;
    *) fail "$label: missing '$needle' in: $haystack" ;;
  esac
}

make_exec() {
  local path="$1" body="$2"
  mkdir -p "$(dirname "$path")"
  printf '%s\n' "$body" > "$path"
  chmod +x "$path"
}

test_override_resolution() {
  local case_dir="$TMP_ROOT/resolve"
  local override="$case_dir/override-blood"
  local repo_blood="$case_dir/root/.toolchain/$PROCHEIRO_BLOOD_VERSION/blood"
  make_exec "$override" '#!/bin/sh
exit 0'
  make_exec "$repo_blood" '#!/bin/sh
exit 0'

  local actual
  actual="$(
    ROOT="$case_dir/root" PROCHEIRO_BLOOD="$override" \
      bash -c '. "$1"; procheiro_resolve_blood >/dev/null && printf "%s" "$BLOOD"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "PROCHEIRO_BLOOD overrides the repository compiler" "$override" "$actual"

  actual="$(
    ROOT="$case_dir/root" env -u PROCHEIRO_BLOOD \
      bash -c '. "$1"; procheiro_resolve_blood >/dev/null && printf "%s" "$BLOOD"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "repository compiler is used without an override" "$repo_blood" "$actual"

  local err
  if err="$(
    ROOT="$case_dir/root" PROCHEIRO_BLOOD="$case_dir/missing-blood" \
      bash -c '. "$1"; procheiro_resolve_blood' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "a missing PROCHEIRO_BLOOD must fail"
  else
    assert_contains "missing override names the variable" "$err" "PROCHEIRO_BLOOD"
  fi

  local empty_root="$TMP_ROOT/no-toolchain"
  mkdir -p "$empty_root"
  if err="$(
    ROOT="$empty_root" env -u PROCHEIRO_BLOOD \
      bash -c '. "$1"; procheiro_resolve_blood' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "a missing repository compiler must fail"
  else
    assert_contains "missing repository compiler points at install-toolchain" "$err" "install-toolchain.sh"
  fi
}

test_expected_std_store() {
  local case_dir="$TMP_ROOT/std-store"
  local root="$case_dir/root"
  make_exec "$root/.toolchain/$PROCHEIRO_BLOOD_VERSION/blood" '#!/bin/sh
exit 0'
  mkdir -p "$root/.toolchain/$PROCHEIRO_BLOOD_VERSION/std-store/k2-std"
  : > "$root/.toolchain/$PROCHEIRO_BLOOD_VERSION/std-store/sysroot.k2"

  local actual
  actual="$(
    ROOT="$root" env -u PROCHEIRO_BLOOD BLOOD_STD_STORE= \
      bash -c '. "$1"; procheiro_resolve_blood >/dev/null && procheiro_ensure_std_store && printf "%s" "$BLOOD_STD_STORE"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "ensure_std_store finds the store beside the compiler" "$root/.toolchain/$PROCHEIRO_BLOOD_VERSION/std-store" "$actual"

  local missing_root="$case_dir/missing-root"
  make_exec "$missing_root/.toolchain/$PROCHEIRO_BLOOD_VERSION/blood" '#!/bin/sh
exit 0'
  local err
  if err="$(
    ROOT="$missing_root" env -u PROCHEIRO_BLOOD BLOOD_STD_STORE= \
      bash -c '. "$1"; procheiro_resolve_blood >/dev/null && procheiro_ensure_std_store' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "missing std-store must fail"
  else
    assert_contains "missing std-store points at install-toolchain" "$err" "install-toolchain.sh"
  fi

  mkdir -p "$root/std"
  : > "$root/std/package.blood"
  if err="$(
    ROOT="$root" env -u PROCHEIRO_BLOOD BLOOD_STD_STORE= \
      bash -c '. "$1"; procheiro_resolve_blood >/dev/null && procheiro_ensure_std_store' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "checkout-local std/ must be refused"
  else
    assert_contains "std/ refusal explains the shadowing package" "$err" "std/"
  fi
  if [ -f "$root/std/package.blood" ]; then
    pass "std/ refusal leaves the checkout untouched"
  else
    fail "std/ refusal deleted the checkout directory"
  fi
}

test_checksum_checks() {
  local case_dir="$TMP_ROOT/checksums"
  mkdir -p "$case_dir"
  printf 'hello\n' > "$case_dir/hello"
  local actual expected err
  expected="5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
  actual="$(
    ROOT="$case_dir" bash -c '. "$1"; procheiro_sha256_file "$2"' _ "$TOOLCHAIN_SH" "$case_dir/hello"
  )"
  assert_eq "sha256 helper hashes file content" "$expected" "$actual"

  if err="$(
    ROOT="$case_dir" bash -c '. "$1"; procheiro_verify_sha256 "test" "0000000000000000000000000000000000000000000000000000000000000000" "$2"' \
      _ "$TOOLCHAIN_SH" "$case_dir/hello" 2>&1
  )"; then
    fail "checksum mismatch must fail"
  else
    assert_contains "checksum mismatch reports expected and actual" "$err" "SHA-256 mismatch"
  fi

  printf 'not a Blood archive\n' > "$case_dir/bad.tar.gz"
  if err="$(
    bash "$INSTALL_TOOLCHAIN" linux-x86_64 --dest "$case_dir/dest" --tarball "$case_dir/bad.tar.gz" 2>&1
  )"; then
    fail "install-toolchain must reject a bad archive checksum"
  else
    assert_contains "install-toolchain reports archive checksum mismatch" "$err" "SHA-256 mismatch"
  fi
  if [ ! -e "$case_dir/dest/.toolchain/$PROCHEIRO_BLOOD_VERSION" ]; then
    pass "failed install leaves no toolchain directory"
  else
    fail "failed install left a toolchain directory behind"
  fi
}

test_pkg_sync_checksum() {
  local case_dir="$TMP_ROOT/pkg-sync"
  local root="$case_dir/root"
  local src="$case_dir/source"
  mkdir -p "$root/.toolchain"
  local pkg
  for pkg in "${PROCHEIRO_PKG_DIRS[@]}"; do
    mkdir -p "$src/$pkg"
    printf 'not the pinned %s package\n' "$pkg" > "$src/$pkg/package.blood"
  done

  local err
  if err="$(
    ROOT="$root" PROCHEIRO_PKG_SRC="$src" \
      bash -c '. "$1"; procheiro_sync_pkgs' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "pkg sync must reject an unpinned tree"
  else
    assert_contains "pkg sync reports tree hash mismatch" "$err" "SHA-256 mismatch"
  fi
  if [ ! -e "$root/pkg" ]; then
    pass "failed pkg sync leaves no pkg tree"
  else
    fail "failed pkg sync left a pkg tree behind"
  fi

  ln -s "$src/abi/package.blood" "$src/color/link.blood"
  if err="$(
    ROOT="$root" PROCHEIRO_PKG_SRC="$src" \
      bash -c '. "$1"; procheiro_sync_pkgs' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "pkg sync must reject symlinks"
  else
    assert_contains "pkg sync rejects symlinks in the source tree" "$err" "symlink"
  fi

  local stale_root="$case_dir/stale-root"
  mkdir -p "$stale_root/pkg"
  local pkg manifest
  for pkg in "${PROCHEIRO_PKG_DIRS[@]}"; do
    mkdir -p "$stale_root/pkg/$pkg"
  done
  for manifest in "${PROCHEIRO_PKG_MANIFESTS[@]}"; do
    mkdir -p "$(dirname "$stale_root/pkg/$manifest")"
    printf 'tampered package content\n' > "$stale_root/pkg/$manifest"
  done
  printf '%s\n' "$PROCHEIRO_PKG_TREE_SHA256" > "$stale_root/pkg/.pkg-sha256"
  if ROOT="$stale_root" \
    bash -c '. "$1"; procheiro_pkgs_current' _ "$TOOLCHAIN_SH" >/dev/null 2>&1; then
    fail "pkgs_current must recompute the content hash"
  else
    pass "pkgs_current rejects content that does not match its stamp"
  fi
}

test_host_tools_and_wrapper() {
  local case_dir="$TMP_ROOT/host"
  local fake_prefix="$case_dir/prefix"
  local fake_clang="$case_dir/fake-clang"
  local fake_pc="$case_dir/fake-pkg-config"
  local wgpu_prefix="$case_dir/wgpu"
  local vulkan_dir="$case_dir/vulkan"
  local root="$case_dir/root"
  local old_clang="$case_dir/old-clang"
  local custom_cc="$case_dir/custom-cc"
  local log="$case_dir/cc.log"

  mkdir -p "$fake_prefix/include/freetype2" "$fake_prefix/include/harfbuzz" "$fake_prefix/lib"
  mkdir -p "$wgpu_prefix/include/webgpu" "$wgpu_prefix/lib" "$vulkan_dir"
  : > "$wgpu_prefix/include/webgpu/webgpu.h"
  : > "$wgpu_prefix/include/webgpu/wgpu.h"
  : > "$wgpu_prefix/lib/libwgpu_native.so"
  : > "$vulkan_dir/libvulkan.so.1"

  make_exec "$fake_clang" '#!/bin/sh
if [ "${1:-}" = "-dumpversion" ]; then
  printf "20.1.0\n"
  exit 0
fi
out=""
prev=""
for arg in "$@"; do
  if [ "$prev" = "-o" ]; then out="$arg"; fi
  prev="$arg"
done
if [ -n "$out" ] && [ -n "${FAKE_WGPU_VERSION_VALUE:-}" ]; then
  {
    printf "#!/bin/sh\n"
    printf "printf \"%%s\\n\" \"%s\"\n" "$FAKE_WGPU_VERSION_VALUE"
  } > "$out"
  chmod +x "$out"
  exit 0
fi
printf "%s\n" "$*" >> "${FAKE_CC_LOG:-/dev/null}"'
  make_exec "$old_clang" '#!/bin/sh
printf "18.1.0\n"'
  make_exec "$fake_pc" '#!/bin/sh
case "${1:-}" in
  --exists)
    if [ -n "${FAIL_PKG:-}" ] && [ "$2" = "$FAIL_PKG" ]; then exit 1; fi
    case " ${FAKE_PC_PACKAGES:-} " in
      *" $2 "*) exit 0 ;;
      *) exit 1 ;;
    esac
    ;;
  --cflags)
    case "$2" in
      freetype2) printf -- "-I%s/include/freetype2\n" "$FAKE_PREFIX" ;;
      harfbuzz) printf -- "-I%s/include/harfbuzz\n" "$FAKE_PREFIX" ;;
      *) printf -- "-I%s/include\n" "$FAKE_PREFIX" ;;
    esac
    ;;
  --libs-only-L)
    printf -- "-L%s/lib\n" "$FAKE_PREFIX"
    ;;
  *) exit 2 ;;
esac'
  make_exec "$custom_cc" '#!/bin/sh
exit 0'

  local err actual
  if err="$(
    ROOT="$root" PROCHEIRO_CLANG="$old_clang" \
      bash -c '. "$1"; procheiro_pick_clang' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "Clang older than 19 must be rejected"
  else
    assert_contains "old Clang reports the minimum version" "$err" "Clang 19+"
  fi

  if err="$(
    ROOT="$root" PROCHEIRO_CLANG="$fake_clang" PKG_CONFIG="$case_dir/missing-pkg-config" \
      bash -c '. "$1"; procheiro_setup_wgpu_cc' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "missing pkg-config must fail wrapper generation"
  else
    assert_contains "missing pkg-config names the prerequisite" "$err" "pkg-config"
  fi

  actual="$(
    ROOT="$case_dir/override-root" BLOOD_CC="$custom_cc" PROCHEIRO_CLANG="$case_dir/missing-clang" \
      bash -c '. "$1"; procheiro_setup_wgpu_cc >/dev/null && printf "%s" "$BLOOD_CC"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "BLOOD_CC override skips host compiler detection" "$custom_cc" "$actual"

  if err="$(
    ROOT="$root" FAKE_PREFIX="$fake_prefix" FAIL_PKG="harfbuzz" FAKE_WGPU_VERSION_VALUE=486539521 \
      PROCHEIRO_CLANG="$fake_clang" PKG_CONFIG="$fake_pc" \
      WGPU_NATIVE_PREFIX="$wgpu_prefix" PROCHEIRO_VULKAN_DIR="$vulkan_dir" \
      bash -c '. "$1"; procheiro_setup_wgpu_cc' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "missing host package must fail wrapper generation"
  else
    assert_contains "missing host package is named" "$err" "harfbuzz"
  fi

  if err="$(
    ROOT="$root" FAKE_PREFIX="$fake_prefix" FAKE_WGPU_VERSION_VALUE=469762048 \
      PROCHEIRO_CLANG="$fake_clang" PKG_CONFIG="$fake_pc" \
      WGPU_NATIVE_PREFIX="$wgpu_prefix" PROCHEIRO_VULKAN_DIR="$vulkan_dir" \
      bash -c '. "$1"; procheiro_setup_wgpu_cc' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "wrong wgpu-native major version must fail wrapper generation"
  else
    assert_contains "wrong wgpu-native version requires v29" "$err" "wgpu-native v29"
  fi

  local missing_wgpu="$case_dir/no-wgpu"
  mkdir -p "$missing_wgpu"
  if err="$(
    ROOT="$root" FAKE_PREFIX="$fake_prefix" \
      PROCHEIRO_CLANG="$fake_clang" PKG_CONFIG="$fake_pc" \
      WGPU_NATIVE_PREFIX="$missing_wgpu" PROCHEIRO_VULKAN_DIR="$vulkan_dir" \
      bash -c '. "$1"; procheiro_setup_wgpu_cc' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "missing wgpu-native must fail wrapper generation"
  else
    assert_contains "missing wgpu-native names its override" "$err" "WGPU_NATIVE_PREFIX"
  fi

  actual="$(
    ROOT="$root" FAKE_PREFIX="$fake_prefix" FAKE_WGPU_VERSION_VALUE=486539521 \
      PROCHEIRO_CLANG="$fake_clang" PKG_CONFIG="$fake_pc" \
      WGPU_NATIVE_PREFIX="$wgpu_prefix" PROCHEIRO_VULKAN_DIR="$vulkan_dir" \
      bash -c '. "$1"; procheiro_setup_wgpu_cc && printf "%s" "$BLOOD_CC"' _ "$TOOLCHAIN_SH"
  )"
  local wrapper="$root/.build/wgpu-cc"
  assert_eq "wrapper generation exports BLOOD_CC" "$wrapper" "$actual"
  if [ -x "$wrapper" ]; then
    pass "generated compiler wrapper is executable"
  else
    fail "generated compiler wrapper is missing or not executable"
  fi
  local content
  content="$(cat "$wrapper" 2>/dev/null || true)"
  assert_contains "wrapper enables Shell UI" "$content" "-DUI_LINUX_HAS_SHELL=1"
  assert_contains "wrapper enables Text UI" "$content" "-DUI_LINUX_HAS_TEXT=1"
  assert_contains "wrapper enables WGPU UI" "$content" "-DUI_LINUX_HAS_WGPU=1"
  assert_contains "wrapper includes wgpu-native headers" "$content" "$wgpu_prefix/include"
  assert_contains "wrapper links the wgpu-native library directory" "$content" "$wgpu_prefix/lib"
  assert_contains "wrapper uses host pkg-config include flags" "$content" "$fake_prefix/include/freetype2"
  if printf '%s' "$content" | grep -F '/nix/store' >/dev/null; then
    fail "generated compiler wrapper contains Nix store paths"
  else
    pass "generated compiler wrapper contains no Nix store paths"
  fi

  if [ -x "$wrapper" ]; then
    FAKE_CC_LOG="$log" "$wrapper" -c probe.c
    local logged
    logged="$(cat "$log" 2>/dev/null || true)"
    assert_contains "wrapper forwards arguments to the compiler" "$logged" "-c probe.c"
    assert_contains "wrapper passes UI defines to the compiler" "$logged" "-DUI_LINUX_HAS_WGPU=1"
    assert_contains "wrapper passes host include flags to the compiler" "$logged" "$fake_prefix/include/freetype2"
  fi
}

test_bootstrap_entry() {
  local case_dir="$TMP_ROOT/bootstrap"
  local root="$case_dir/repo"
  mkdir -p "$root/scripts"
  cp "$BOOTSTRAP" "$TOOLCHAIN_SH" "$root/scripts/"
  chmod +x "$root/scripts/bootstrap.sh"

  local err
  if err="$(bash "$root/scripts/bootstrap.sh" 2>&1)"; then
    fail "bootstrap without Blood must fail"
  else
    assert_contains "bootstrap missing Blood points at install-toolchain" "$err" "install-toolchain.sh"
  fi

  make_exec "$root/.toolchain/$PROCHEIRO_BLOOD_VERSION/blood" '#!/bin/sh
exit 0'
  mkdir -p "$root/.toolchain/$PROCHEIRO_BLOOD_VERSION/std-store/k2-std" "$root/std"
  : > "$root/.toolchain/$PROCHEIRO_BLOOD_VERSION/std-store/sysroot.k2"
  : > "$root/std/package.blood"
  if err="$(
    env -u PROCHEIRO_BLOOD BLOOD_STD_STORE= bash "$root/scripts/bootstrap.sh" 2>&1
  )"; then
    fail "bootstrap must refuse a checkout-local std directory"
  else
    assert_contains "bootstrap refusal names the shadowing std/ directory" "$err" "std/"
  fi
}

test_override_resolution
test_expected_std_store
test_checksum_checks
test_pkg_sync_checksum
test_host_tools_and_wrapper
test_bootstrap_entry

if [ "$failures" -ne 0 ]; then
  printf '%d script check(s) failed\n' "$failures" >&2
  exit 1
fi
printf 'script checks passed\n'
