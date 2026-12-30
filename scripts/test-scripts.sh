#!/usr/bin/env bash
# Script-level checks for the repository toolchain scripts.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOLCHAIN_SH="$ROOT/scripts/toolchain.sh"
BOOTSTRAP="$ROOT/scripts/bootstrap.sh"
BASH_BIN="$(command -v bash)"
# shellcheck source=scripts/toolchain.sh
. "$TOOLCHAIN_SH"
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

make_blood() {
  local path="$1" version="$2"
  make_exec "$path" "#!/bin/sh
if [ \"\${1:-}\" = \"--version\" ]; then
  printf 'blood ${version} (store vintage #test)\\n'
  exit 0
fi
exit 0"
}

make_compiler_cmd() {
  local path="$1" status="${2:-0}"
  make_exec "$path" "#!/bin/sh
if [ \"\${1:-}\" = \"--version\" ]; then
  if [ '${status}' -eq 0 ]; then
    printf 'fake compiler 1.0\\n'
  fi
  exit '${status}'
fi
exit 0"
}

test_blood_resolution() {
  local case_dir="$TMP_ROOT/blood"
  local path_bin="$case_dir/path-bin"
  local root="$case_dir/root"
  local override="$case_dir/override-blood"
  local wrong="$case_dir/wrong-blood"
  mkdir -p "$root"
  make_blood "$path_bin/blood" "$PROCHEIRO_BLOOD_VERSION"
  make_blood "$override" "$PROCHEIRO_BLOOD_VERSION"
  make_blood "$wrong" "0.0.26"

  local actual
  actual="$(
    ROOT="$root" PATH="$path_bin:$PATH" env -u PROCHEIRO_BLOOD \
      "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && printf "%s" "$BLOOD"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "Blood 0.0.24 resolves from PATH" "$path_bin/blood" "$actual"

  actual="$(
    ROOT="$root" PATH="$path_bin:$PATH" PROCHEIRO_BLOOD="$override" \
      "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && printf "%s" "$BLOOD"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "PROCHEIRO_BLOOD overrides the PATH compiler" "$override" "$actual"

  local err
  if err="$(
    ROOT="$root" PATH="$path_bin:$PATH" PROCHEIRO_BLOOD="$wrong" \
      "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "Blood 0.0.26 must be rejected"
  else
    assert_contains "wrong Blood version requires 0.0.24" "$err" "Blood 0.0.24 is required"
  fi

  local empty_path="$case_dir/empty"
  mkdir -p "$empty_path"
  if err="$(
    ROOT="$root" env -u PROCHEIRO_BLOOD PATH="$empty_path" \
      "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "missing Blood on PATH must fail"
  else
    assert_contains "missing Blood points at PATH or PROCHEIRO_BLOOD" "$err" "PROCHEIRO_BLOOD"
  fi

  if err="$(
    ROOT="$root" PATH="$path_bin:$PATH" PROCHEIRO_BLOOD="$case_dir/missing-blood" \
      "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "missing PROCHEIRO_BLOOD must fail"
  else
    assert_contains "missing override names the variable" "$err" "PROCHEIRO_BLOOD"
  fi
}

test_std_store() {
  local case_dir="$TMP_ROOT/std-store"
  local compiler_dir="$case_dir/compiler"
  local root="$case_dir/root"
  mkdir -p "$root"
  make_blood "$compiler_dir/blood" "$PROCHEIRO_BLOOD_VERSION"
  mkdir -p "$compiler_dir/std-store/k2-std"
  : > "$compiler_dir/std-store/sysroot.k2"

  local actual
  actual="$(
    ROOT="$root" PROCHEIRO_BLOOD="$compiler_dir/blood" env -u BLOOD_STD_STORE \
      "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && procheiro_ensure_std_store && printf "%s" "$BLOOD_STD_STORE"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "std-store is found beside the Blood compiler" "$compiler_dir/std-store" "$actual"

  local missing_dir="$case_dir/missing-compiler"
  make_blood "$missing_dir/blood" "$PROCHEIRO_BLOOD_VERSION"
  local err
  if err="$(
    ROOT="$root" PROCHEIRO_BLOOD="$missing_dir/blood" env -u BLOOD_STD_STORE \
      "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && procheiro_ensure_std_store' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "missing std-store must fail"
  else
    assert_contains "missing std-store reports the requirement" "$err" "std-store"
  fi

  mkdir -p "$root/std"
  : > "$root/std/package.blood"
  if err="$(
    ROOT="$root" PROCHEIRO_BLOOD="$compiler_dir/blood" env -u BLOOD_STD_STORE \
      "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && procheiro_ensure_std_store' _ "$TOOLCHAIN_SH" 2>&1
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

test_blood_cc() {
  local case_dir="$TMP_ROOT/blood-cc"
  local bin_dir="$case_dir/bin"
  local root="$case_dir/root"
  local absolute_cc="$case_dir/absolute-cc"
  local broken_cc="$case_dir/broken-cc"
  mkdir -p "$root" "$bin_dir"
  make_compiler_cmd "$bin_dir/my-cc"
  make_compiler_cmd "$absolute_cc"
  make_compiler_cmd "$broken_cc" 1

  local err actual
  if err="$(
    ROOT="$root" env -u BLOOD_CC \
      "$BASH_BIN" -c '. "$1"; procheiro_require_blood_cc' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "missing BLOOD_CC must fail"
  else
    assert_contains "missing BLOOD_CC names the variable" "$err" "BLOOD_CC"
  fi

  actual="$(
    ROOT="$root" PATH="$bin_dir:$PATH" BLOOD_CC="my-cc" \
      "$BASH_BIN" -c '. "$1"; procheiro_require_blood_cc >/dev/null && printf "%s" "$BLOOD_CC"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "BLOOD_CC resolves a command from PATH" "$bin_dir/my-cc" "$actual"

  actual="$(
    ROOT="$root" BLOOD_CC="$absolute_cc" \
      "$BASH_BIN" -c '. "$1"; procheiro_require_blood_cc >/dev/null && printf "%s" "$BLOOD_CC"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "BLOOD_CC accepts an executable path" "$absolute_cc" "$actual"

  if err="$(
    ROOT="$root" BLOOD_CC="$broken_cc" \
      "$BASH_BIN" -c '. "$1"; procheiro_require_blood_cc' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "non-working BLOOD_CC must fail"
  else
    assert_contains "non-working BLOOD_CC reports the failure" "$err" "not a working compiler command"
  fi

  if err="$(
    ROOT="$root" BLOOD_CC="$case_dir/missing-cc" \
      "$BASH_BIN" -c '. "$1"; procheiro_require_blood_cc' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "missing BLOOD_CC path must fail"
  else
    assert_contains "missing BLOOD_CC path names the variable" "$err" "BLOOD_CC"
  fi
}

test_pkg_sync_checksum() {
  local case_dir="$TMP_ROOT/pkg-sync"
  local root="$case_dir/root"
  local src="$case_dir/source"
  mkdir -p "$root"
  local pkg
  for pkg in "${PROCHEIRO_PKG_DIRS[@]}"; do
    mkdir -p "$src/$pkg"
    printf 'not the pinned %s package\n' "$pkg" > "$src/$pkg/package.blood"
  done

  local err
  if err="$(
    ROOT="$root" PROCHEIRO_PKG_SRC="$src" \
      "$BASH_BIN" -c '. "$1"; procheiro_sync_pkgs' _ "$TOOLCHAIN_SH" 2>&1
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
      "$BASH_BIN" -c '. "$1"; procheiro_sync_pkgs' _ "$TOOLCHAIN_SH" 2>&1
  )"; then
    fail "pkg sync must reject symlinks"
  else
    assert_contains "pkg sync rejects symlinks in the source tree" "$err" "symlink"
  fi

  local stale_root="$case_dir/stale-root"
  mkdir -p "$stale_root/pkg"
  local manifest
  for pkg in "${PROCHEIRO_PKG_DIRS[@]}"; do
    mkdir -p "$stale_root/pkg/$pkg"
  done
  for manifest in "${PROCHEIRO_PKG_MANIFESTS[@]}"; do
    mkdir -p "$(dirname "$stale_root/pkg/$manifest")"
    printf 'tampered package content\n' > "$stale_root/pkg/$manifest"
  done
  printf '%s\n' "$PROCHEIRO_PKG_TREE_SHA256" > "$stale_root/pkg/.pkg-sha256"
  if ROOT="$stale_root" \
    "$BASH_BIN" -c '. "$1"; procheiro_pkgs_current' _ "$TOOLCHAIN_SH" >/dev/null 2>&1; then
    fail "pkgs_current must recompute the content hash"
  else
    pass "pkgs_current rejects content that does not match its stamp"
  fi
}

test_bootstrap_entry() {
  local case_dir="$TMP_ROOT/bootstrap"
  local root="$case_dir/repo"
  local bin_dir="$case_dir/bin"
  local bad_pkg_src="$case_dir/bad-pkg"
  mkdir -p "$root/scripts" "$bin_dir"
  cp "$BOOTSTRAP" "$TOOLCHAIN_SH" "$root/scripts/"
  chmod +x "$root/scripts/bootstrap.sh"

  make_blood "$bin_dir/blood" "$PROCHEIRO_BLOOD_VERSION"
  mkdir -p "$bin_dir/std-store/k2-std"
  : > "$bin_dir/std-store/sysroot.k2"
  local cc="$case_dir/cc"
  make_compiler_cmd "$cc"
  local pkg
  for pkg in "${PROCHEIRO_PKG_DIRS[@]}"; do
    mkdir -p "$bad_pkg_src/$pkg"
    printf 'bad\n' > "$bad_pkg_src/$pkg/package.blood"
  done

  local err
  if err="$(
    ROOT="$root" PROCHEIRO_BLOOD="$case_dir/missing-blood" \
      "$BASH_BIN" "$root/scripts/bootstrap.sh" 2>&1
  )"; then
    fail "bootstrap without Blood must fail"
  else
    assert_contains "bootstrap missing Blood names the variable" "$err" "PROCHEIRO_BLOOD"
  fi

  if err="$(
    ROOT="$root" PATH="$bin_dir:$PATH" env -u PROCHEIRO_BLOOD -u BLOOD_CC \
      "$BASH_BIN" "$root/scripts/bootstrap.sh" 2>&1
  )"; then
    fail "bootstrap without BLOOD_CC must fail"
  else
    assert_contains "bootstrap missing BLOOD_CC names the variable" "$err" "BLOOD_CC"
  fi

  if err="$(
    ROOT="$root" PATH="$bin_dir:$PATH" env -u PROCHEIRO_BLOOD BLOOD_CC="$cc" \
      PROCHEIRO_PKG_SRC="$bad_pkg_src" "$BASH_BIN" "$root/scripts/bootstrap.sh" 2>&1
  )"; then
    fail "bootstrap must reject an unpinned pkg tree"
  else
    assert_contains "bootstrap pkg sync reports tree hash mismatch" "$err" "SHA-256 mismatch"
  fi
}

test_blood_resolution
test_std_store
test_blood_cc
test_pkg_sync_checksum
test_bootstrap_entry

if [ "$failures" -ne 0 ]; then
  printf '%d script check(s) failed\n' "$failures" >&2
  exit 1
fi
printf 'script checks passed\n'
