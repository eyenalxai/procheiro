#!/usr/bin/env bash
# Download, SHA-256-verify, and install the pinned Blood 0.0.24 compiler and
# sealed standard-library store into the repository toolchain directory.
#
# Usage:
#   scripts/install-toolchain.sh [linux-x86_64|linux-arm64] [--dest DIR] [--tarball FILE] [--force]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=scripts/toolchain.sh
. "$ROOT/scripts/toolchain.sh"

PLATFORM=""
DEST_ROOT="$ROOT"
LOCAL_TARBALL=""
FORCE=0

usage() {
  printf 'usage: scripts/install-toolchain.sh [linux-x86_64|linux-arm64] [--dest DIR] [--tarball FILE] [--force]\n'
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    linux-x86_64|linux-arm64)
      PLATFORM="$1"
      shift
      ;;
    --dest)
      [ "$#" -ge 2 ] || { printf 'install-toolchain.sh: --dest requires a directory\n' >&2; exit 2; }
      DEST_ROOT="$2"
      shift 2
      ;;
    --tarball)
      [ "$#" -ge 2 ] || { printf 'install-toolchain.sh: --tarball requires a file\n' >&2; exit 2; }
      LOCAL_TARBALL="$2"
      shift 2
      ;;
    --force)
      FORCE=1
      shift
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
done

if [ -z "$PLATFORM" ]; then
  PLATFORM="$(procheiro_host_platform)" || exit 2
fi
TAR_NAME="$(procheiro_archive_name "$PLATFORM")" || exit 2
EXPECTED_SHA="$(procheiro_archive_sha256 "$PLATFORM")" || exit 2
BIN_SHA="$(procheiro_blood_bin_sha256 "$PLATFORM")" || exit 2
DEV_BIN_SHA="$(procheiro_blood_dev_bin_sha256 "$PLATFORM")" || exit 2

TC_DIR="$DEST_ROOT/.toolchain/$PROCHEIRO_BLOOD_VERSION"

already_installed() {
  [ -x "$TC_DIR/blood" ] || return 1
  [ -x "$TC_DIR/blood-dev" ] || return 1
  [ -f "$TC_DIR/std-store/sysroot.k2" ] || return 1
  [ -d "$TC_DIR/std-store/k2-std" ] || return 1
  [ "$(procheiro_sha256_file "$TC_DIR/blood")" = "$BIN_SHA" ] || return 1
  [ "$(procheiro_sha256_file "$TC_DIR/blood-dev")" = "$DEV_BIN_SHA" ] || return 1
}

if [ "$FORCE" -eq 0 ] && already_installed; then
  printf 'Blood %s (%s) already installed at %s\n' \
    "$PROCHEIRO_BLOOD_VERSION" "$PLATFORM" "$TC_DIR"
  exit 0
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/procheiro-toolchain.XXXXXX")"
STAGE=""
cleanup() {
  if [ -n "$STAGE" ]; then
    procheiro_rm_tree_writable "$STAGE" 2>/dev/null || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

TAR_PATH="$TMP_DIR/$TAR_NAME"
if [ -n "$LOCAL_TARBALL" ]; then
  if [ ! -f "$LOCAL_TARBALL" ]; then
    printf 'install-toolchain.sh: tarball not found: %s\n' "$LOCAL_TARBALL" >&2
    exit 1
  fi
  cp "$LOCAL_TARBALL" "$TAR_PATH"
else
  if ! command -v curl >/dev/null 2>&1; then
    printf 'install-toolchain.sh: curl is required to download %s.\n' "$TAR_NAME" >&2
    exit 1
  fi
  TAR_URL="https://github.com/anomalyco/blood/releases/download/$PROCHEIRO_BLOOD_TAG/$TAR_NAME"
  curl -fsSL --retry 3 --retry-delay 2 "$TAR_URL" -o "$TAR_PATH"
fi

procheiro_verify_sha256 "install-toolchain.sh" "$EXPECTED_SHA" "$TAR_PATH" || exit 1

mkdir -p "$DEST_ROOT/.toolchain"
STAGE="$(mktemp -d "$DEST_ROOT/.toolchain/.install.XXXXXX")"
mkdir "$STAGE/current"
tar -xzf "$TAR_PATH" -C "$STAGE/current"

for program in blood blood-dev; do
  if [ ! -f "$STAGE/current/$program" ]; then
    printf 'install-toolchain.sh: archive is missing %s\n' "$program" >&2
    exit 1
  fi
  chmod 0755 "$STAGE/current/$program"
done
procheiro_verify_sha256 "install-toolchain.sh" "$BIN_SHA" "$STAGE/current/blood" || exit 1
procheiro_verify_sha256 "install-toolchain.sh" "$DEV_BIN_SHA" "$STAGE/current/blood-dev" || exit 1

if [ ! -f "$STAGE/current/std-store/sysroot.k2" ] || [ ! -d "$STAGE/current/std-store/k2-std" ]; then
  printf 'install-toolchain.sh: archive is missing the sealed std-store (sysroot.k2 and k2-std)\n' >&2
  exit 1
fi

if [ -e "$TC_DIR" ]; then
  mv "$TC_DIR" "$STAGE/previous"
fi
if ! mv "$STAGE/current" "$TC_DIR"; then
  if [ -e "$STAGE/previous" ]; then
    mv "$STAGE/previous" "$TC_DIR"
  fi
  printf 'install-toolchain.sh: failed to move the verified toolchain into %s\n' "$TC_DIR" >&2
  exit 1
fi

printf 'installed Blood %s (%s) at %s\n' \
  "$PROCHEIRO_BLOOD_VERSION" "$PLATFORM" "$TC_DIR"
