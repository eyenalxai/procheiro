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

# Independently computed SHA-256 of the sorted `<sha256>  <relpath>` manifest
# for the deterministic source tree created by make_pkg_fixture.
FIXTURE_PKG_TREE_SHA256="849a1f19cf91187350312c88bcfed41f36114e78d916b0d0513b1dce49bd67ca"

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

assert_fails() {
  local label="$1" needle="$2"
  shift 2
  local err
  if err="$("$@" 2>&1)"; then
    fail "$label: command unexpectedly succeeded"
  else
    assert_contains "$label" "$err" "$needle"
  fi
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

make_std_store() {
  local dir="$1"
  mkdir -p "$dir/k2-std"
  : > "$dir/sysroot.k2"
}

make_pkg_fixture() {
  local base="$1" pkg
  for pkg in "${PROCHEIRO_PKG_DIRS[@]}"; do
    mkdir -p "$base/$pkg"
    printf 'fixture %s package\n' "$pkg" > "$base/$pkg/package.blood"
  done
}

make_unpinned_pkg_source() {
  local base="$1" pkg
  for pkg in "${PROCHEIRO_PKG_DIRS[@]}"; do
    mkdir -p "$base/$pkg"
    printf 'not the pinned %s package\n' "$pkg" > "$base/$pkg/package.blood"
  done
}

run_fixture_sync() {
  local root="$1" src="$2"
  ROOT="$root" PROCHEIRO_PKG_SRC="$src" \
    "$BASH_BIN" -c '. "$1"; PROCHEIRO_PKG_TREE_SHA256="$2"; procheiro_sync_pkgs' \
    _ "$TOOLCHAIN_SH" "$FIXTURE_PKG_TREE_SHA256"
}

fixture_pkgs_current() {
  local root="$1"
  ROOT="$root" "$BASH_BIN" -c \
    '. "$1"; PROCHEIRO_PKG_TREE_SHA256="$2"; procheiro_pkgs_current' \
    _ "$TOOLCHAIN_SH" "$FIXTURE_PKG_TREE_SHA256" >/dev/null 2>&1
}

assert_pkgs_current() {
  local label="$1" root="$2" expected="$3" actual
  if fixture_pkgs_current "$root"; then
    actual=true
  else
    actual=false
  fi
  assert_eq "$label" "$expected" "$actual"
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
    env -u PROCHEIRO_BLOOD ROOT="$root" PATH="$path_bin:$PATH" \
      "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && printf "%s" "$BLOOD"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "Blood 0.0.24 resolves from PATH" "$path_bin/blood" "$actual"

  actual="$(
    env ROOT="$root" PATH="$path_bin:$PATH" PROCHEIRO_BLOOD="$override" \
      "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && printf "%s" "$BLOOD"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "PROCHEIRO_BLOOD overrides the PATH compiler" "$override" "$actual"

  assert_fails "wrong Blood version requires 0.0.24" "Blood 0.0.24 is required" \
    env ROOT="$root" PATH="$path_bin:$PATH" PROCHEIRO_BLOOD="$wrong" \
    "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood' _ "$TOOLCHAIN_SH"

  local empty_path="$case_dir/empty"
  mkdir -p "$empty_path"
  assert_fails "missing Blood points at PATH or PROCHEIRO_BLOOD" "PROCHEIRO_BLOOD" \
    env -u PROCHEIRO_BLOOD ROOT="$root" PATH="$empty_path" \
    "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood' _ "$TOOLCHAIN_SH"

  assert_fails "missing override names the variable" "PROCHEIRO_BLOOD" \
    env ROOT="$root" PATH="$path_bin:$PATH" PROCHEIRO_BLOOD="$case_dir/missing-blood" \
    "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood' _ "$TOOLCHAIN_SH"
}

test_std_store() {
  local case_dir="$TMP_ROOT/std-store"
  local compiler_dir="$case_dir/compiler"
  local root="$case_dir/root"
  mkdir -p "$root"
  make_blood "$compiler_dir/blood" "$PROCHEIRO_BLOOD_VERSION"
  make_std_store "$compiler_dir/std-store"

  local actual
  actual="$(
    env -u BLOOD_STD_STORE ROOT="$root" PROCHEIRO_BLOOD="$compiler_dir/blood" \
      "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && procheiro_ensure_std_store && printf "%s" "$BLOOD_STD_STORE"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "std-store is found beside the Blood compiler" "$compiler_dir/std-store" "$actual"

  local explicit_store="$case_dir/explicit-store"
  make_std_store "$explicit_store"
  actual="$(
    env ROOT="$root" PROCHEIRO_BLOOD="$compiler_dir/blood" BLOOD_STD_STORE="$explicit_store" \
      "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && procheiro_ensure_std_store && printf "%s" "$BLOOD_STD_STORE"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "explicit BLOOD_STD_STORE overrides the compiler std-store" "$explicit_store" "$actual"

  local missing_sysroot="$case_dir/missing-sysroot"
  mkdir -p "$missing_sysroot/k2-std"
  assert_fails "explicit BLOOD_STD_STORE without sysroot.k2 is rejected" "sysroot.k2" \
    env ROOT="$root" PROCHEIRO_BLOOD="$compiler_dir/blood" BLOOD_STD_STORE="$missing_sysroot" \
    "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && procheiro_ensure_std_store' _ "$TOOLCHAIN_SH"

  local missing_k2_std="$case_dir/missing-k2-std"
  mkdir -p "$missing_k2_std"
  : > "$missing_k2_std/sysroot.k2"
  assert_fails "explicit BLOOD_STD_STORE without k2-std is rejected" "k2-std" \
    env ROOT="$root" PROCHEIRO_BLOOD="$compiler_dir/blood" BLOOD_STD_STORE="$missing_k2_std" \
    "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && procheiro_ensure_std_store' _ "$TOOLCHAIN_SH"

  local missing_dir="$case_dir/missing-compiler"
  make_blood "$missing_dir/blood" "$PROCHEIRO_BLOOD_VERSION"
  assert_fails "missing std-store reports the requirement" "std-store" \
    env -u BLOOD_STD_STORE ROOT="$root" PROCHEIRO_BLOOD="$missing_dir/blood" \
    "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && procheiro_ensure_std_store' _ "$TOOLCHAIN_SH"

  mkdir -p "$root/std"
  : > "$root/std/package.blood"
  assert_fails "std/ refusal explains the shadowing package" "std/" \
    env -u BLOOD_STD_STORE ROOT="$root" PROCHEIRO_BLOOD="$compiler_dir/blood" \
    "$BASH_BIN" -c '. "$1"; procheiro_resolve_blood >/dev/null && procheiro_ensure_std_store' _ "$TOOLCHAIN_SH"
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

  assert_fails "missing BLOOD_CC names the variable" "BLOOD_CC" \
    env -u BLOOD_CC ROOT="$root" \
    "$BASH_BIN" -c '. "$1"; procheiro_require_blood_cc' _ "$TOOLCHAIN_SH"

  local actual
  actual="$(
    env ROOT="$root" PATH="$bin_dir:$PATH" BLOOD_CC="my-cc" \
      "$BASH_BIN" -c '. "$1"; procheiro_require_blood_cc >/dev/null && printf "%s" "$BLOOD_CC"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "BLOOD_CC resolves a command from PATH" "$bin_dir/my-cc" "$actual"

  actual="$(
    env ROOT="$root" BLOOD_CC="$absolute_cc" \
      "$BASH_BIN" -c '. "$1"; procheiro_require_blood_cc >/dev/null && printf "%s" "$BLOOD_CC"' _ "$TOOLCHAIN_SH"
  )"
  assert_eq "BLOOD_CC accepts an executable path" "$absolute_cc" "$actual"

  assert_fails "non-working BLOOD_CC reports the failure" "not a working compiler command" \
    env ROOT="$root" BLOOD_CC="$broken_cc" \
    "$BASH_BIN" -c '. "$1"; procheiro_require_blood_cc' _ "$TOOLCHAIN_SH"

  assert_fails "missing BLOOD_CC path names the variable" "BLOOD_CC" \
    env ROOT="$root" BLOOD_CC="$case_dir/missing-cc" \
    "$BASH_BIN" -c '. "$1"; procheiro_require_blood_cc' _ "$TOOLCHAIN_SH"
}

test_pkg_sync_checksum() {
  local case_dir="$TMP_ROOT/pkg-sync"
  local root="$case_dir/root"
  local src="$case_dir/source"
  mkdir -p "$root"
  make_unpinned_pkg_source "$src"

  assert_fails "pkg sync reports tree hash mismatch" "SHA-256 mismatch" \
    env ROOT="$root" PROCHEIRO_PKG_SRC="$src" \
    "$BASH_BIN" -c '. "$1"; procheiro_sync_pkgs' _ "$TOOLCHAIN_SH"
  if [ ! -e "$root/pkg" ]; then
    pass "failed pkg sync leaves no pkg tree"
  else
    fail "failed pkg sync left a pkg tree behind"
  fi

  ln -s "$src/abi/package.blood" "$src/color/link.blood"
  assert_fails "pkg sync rejects symlinks in the source tree" "symlink" \
    env ROOT="$root" PROCHEIRO_PKG_SRC="$src" \
    "$BASH_BIN" -c '. "$1"; procheiro_sync_pkgs' _ "$TOOLCHAIN_SH"

  local stale_root="$case_dir/stale-root"
  local pkg
  for pkg in "${PROCHEIRO_PKG_DIRS[@]}"; do
    mkdir -p "$stale_root/pkg/$pkg"
    printf 'tampered package content\n' > "$stale_root/pkg/$pkg/package.blood"
  done
  printf '%s\n' "$PROCHEIRO_PKG_TREE_SHA256" > "$stale_root/pkg/.pkg-sha256"
  printf '%s\n' "$PROCHEIRO_BLOOD_COMMIT" > "$stale_root/pkg/.pkg-revision"
  if env ROOT="$stale_root" \
    "$BASH_BIN" -c '. "$1"; procheiro_pkgs_current' _ "$TOOLCHAIN_SH" >/dev/null 2>&1; then
    fail "pkgs_current must recompute the content hash"
  else
    pass "pkgs_current rejects content that does not match its stamp"
  fi
}

test_pkg_sync_fixture() {
  local case_dir="$TMP_ROOT/pkg-fixture"
  local root="$case_dir/root"
  local src="$case_dir/source"
  local unpinned="$case_dir/unpinned"
  mkdir -p "$root"
  make_pkg_fixture "$src"
  make_unpinned_pkg_source "$unpinned"

  if run_fixture_sync "$root" "$src" >/dev/null 2>&1; then
    pass "fixture pkg sync succeeds"
  else
    fail "fixture pkg sync failed"
  fi
  assert_pkgs_current "fixture pkg sync writes a current tree" "$root" true
  local actual_sha actual_revision
  actual_sha="$(cat "$root/pkg/.pkg-sha256" 2>/dev/null || true)"
  actual_revision="$(cat "$root/pkg/.pkg-revision" 2>/dev/null || true)"
  assert_eq "fixture pkg sync records the fixture tree hash" "$FIXTURE_PKG_TREE_SHA256" "$actual_sha"
  assert_eq "fixture pkg sync records the pinned Blood revision" "$PROCHEIRO_BLOOD_COMMIT" "$actual_revision"

  printf 'tampered\n' >> "$root/pkg/abi/package.blood"
  assert_pkgs_current "pkgs_current rejects tampered content" "$root" false
  printf 'fixture abi package\n' > "$root/pkg/abi/package.blood"

  printf '0000000000000000000000000000000000000000000000000000000000000000\n' \
    > "$root/pkg/.pkg-sha256"
  assert_pkgs_current "pkgs_current rejects an altered .pkg-sha256 stamp" "$root" false
  rm "$root/pkg/.pkg-sha256"
  assert_pkgs_current "pkgs_current rejects a missing .pkg-sha256 stamp" "$root" false
  printf '%s\n' "$FIXTURE_PKG_TREE_SHA256" > "$root/pkg/.pkg-sha256"

  printf 'wrong-revision\n' > "$root/pkg/.pkg-revision"
  assert_pkgs_current "pkgs_current rejects an altered .pkg-revision stamp" "$root" false
  printf '%s\n' "$PROCHEIRO_BLOOD_COMMIT" > "$root/pkg/.pkg-revision"

  : > "$root/pkg/unexpected.blood"
  assert_pkgs_current "pkgs_current rejects an extra pkg root entry" "$root" false
  rm "$root/pkg/unexpected.blood"

  assert_pkgs_current "restored fixture pkg tree is current" "$root" true

  printf 'stale\n' >> "$root/pkg/color/package.blood"
  assert_pkgs_current "tampered tree is not current before resync" "$root" false
  if run_fixture_sync "$root" "$src" >/dev/null 2>&1; then
    pass "fixture pkg resync succeeds"
  else
    fail "fixture pkg resync failed"
  fi
  assert_pkgs_current "successful fixture resync restores current tree" "$root" true

  printf 'stale before failed resync\n' >> "$root/pkg/ui/package.blood"
  assert_pkgs_current "tree is not current before failed resync" "$root" false
  assert_fails "failed resync reports fixture hash mismatch" "SHA-256 mismatch" \
    env ROOT="$root" PROCHEIRO_PKG_SRC="$unpinned" \
    "$BASH_BIN" -c '. "$1"; PROCHEIRO_PKG_TREE_SHA256="$2"; procheiro_sync_pkgs' \
    _ "$TOOLCHAIN_SH" "$FIXTURE_PKG_TREE_SHA256"
  if [ ! -e "$root/pkg" ]; then
    pass "failed resync removes the previously invalid pkg tree"
  else
    fail "failed resync left an invalid pkg tree behind"
  fi
  if [ -d "$root/.build" ] && \
    [ -n "$(find "$root/.build" -mindepth 1 -maxdepth 1 -name 'packages.*' -print -quit 2>/dev/null)" ]; then
    fail "pkg sync cleanup left staging directories behind"
  else
    pass "pkg sync cleanup leaves no staging directories"
  fi
}

test_bootstrap_entry() {
  local case_dir="$TMP_ROOT/bootstrap"
  local root="$case_dir/repo"
  local success_root="$case_dir/repo-success"
  local bin_dir="$case_dir/bin"
  local bad_pkg_src="$case_dir/bad-pkg"
  local fixture_src="$case_dir/fixture-pkg"
  local cc="$case_dir/cc"
  mkdir -p "$root/scripts" "$success_root/scripts" "$bin_dir"
  cp "$BOOTSTRAP" "$root/scripts/bootstrap.sh"
  cp "$TOOLCHAIN_SH" "$root/scripts/toolchain.sh"
  chmod +x "$root/scripts/bootstrap.sh"
  cp "$BOOTSTRAP" "$success_root/scripts/bootstrap.sh"
  sed "s/^PROCHEIRO_PKG_TREE_SHA256=.*/PROCHEIRO_PKG_TREE_SHA256=\"$FIXTURE_PKG_TREE_SHA256\"/" \
    "$TOOLCHAIN_SH" > "$success_root/scripts/toolchain.sh"
  chmod +x "$success_root/scripts/bootstrap.sh"

  make_blood "$bin_dir/blood" "$PROCHEIRO_BLOOD_VERSION"
  make_std_store "$bin_dir/std-store"
  make_compiler_cmd "$cc"
  make_unpinned_pkg_source "$bad_pkg_src"
  make_pkg_fixture "$fixture_src"

  assert_fails "bootstrap without Blood names PROCHEIRO_BLOOD" "PROCHEIRO_BLOOD" \
    env ROOT="$root" PROCHEIRO_BLOOD="$case_dir/missing-blood" \
    "$BASH_BIN" "$root/scripts/bootstrap.sh"

  assert_fails "bootstrap without BLOOD_CC names BLOOD_CC" "BLOOD_CC" \
    env -u PROCHEIRO_BLOOD -u BLOOD_STD_STORE -u BLOOD_CC ROOT="$root" PATH="$bin_dir:$PATH" \
    "$BASH_BIN" "$root/scripts/bootstrap.sh"

  assert_fails "bootstrap pkg sync reports tree hash mismatch" "SHA-256 mismatch" \
    env -u PROCHEIRO_BLOOD -u BLOOD_STD_STORE ROOT="$root" PATH="$bin_dir:$PATH" BLOOD_CC="$cc" \
    PROCHEIRO_PKG_SRC="$bad_pkg_src" \
    "$BASH_BIN" "$root/scripts/bootstrap.sh"

  local out
  if out="$(
    env -u PROCHEIRO_BLOOD -u BLOOD_STD_STORE ROOT="$success_root" PATH="$bin_dir:$PATH" \
      BLOOD_CC="$cc" PROCHEIRO_PKG_SRC="$fixture_src" \
      "$BASH_BIN" "$success_root/scripts/bootstrap.sh" 2>&1
  )"; then
    pass "bootstrap succeeds with a pinned fixture pkg tree"
  else
    fail "bootstrap with a pinned fixture pkg tree failed: $out"
  fi
  assert_contains "bootstrap success reports ready" "$out" "bootstrap: ready"
  assert_pkgs_current "bootstrap syncs a current fixture pkg tree" "$success_root" true
  local actual_sha actual_revision
  actual_sha="$(cat "$success_root/pkg/.pkg-sha256" 2>/dev/null || true)"
  actual_revision="$(cat "$success_root/pkg/.pkg-revision" 2>/dev/null || true)"
  assert_eq "bootstrap pkg stamp records fixture hash" "$FIXTURE_PKG_TREE_SHA256" "$actual_sha"
  assert_eq "bootstrap pkg stamp records pinned revision" "$PROCHEIRO_BLOOD_COMMIT" "$actual_revision"
  if [ ! -e "$success_root/.build/wgpu-cc" ] && [ ! -e "$success_root/.toolchain" ]; then
    pass "bootstrap creates neither .build/wgpu-cc nor .toolchain"
  else
    fail "bootstrap created an unexpected compiler wrapper or .toolchain"
  fi
}

test_blood_resolution
test_std_store
test_blood_cc
test_pkg_sync_checksum
test_pkg_sync_fixture
test_bootstrap_entry

if [ "$failures" -ne 0 ]; then
  printf '%d script check(s) failed\n' "$failures" >&2
  exit 1
fi
printf 'script checks passed\n'
