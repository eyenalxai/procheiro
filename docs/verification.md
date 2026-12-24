# Verification and acceptance notes

Commands and observed outcomes for the packaging, systemd user unit, and
acceptance work. Re-run these on a live Hyprland session after changes.

## Fresh build from a clean copy

Run from a copy of the repository with `.blood/` excluded:

```sh
blood check
blood test
blood lint

mkdir -p bin
blood build procheiro_daemon.main -o bin/procheiro-daemon
blood build procheiro_client.main -o bin/procheiro-client
./procheiro-picker/build.sh -o bin/procheiro-picker
./procheiro-picker/verify.sh
```

Observed with Blood 0.0.19, Clang 23.1.5, Hyprland 0.57.2, and Omarchy 4.6.2:

- `blood check` -> `ok: check` (exit 0).
- `blood test` -> `ok listed=0 picked=149 executed=149 passed=149 failed=0 skipped=0 refused=0` (exit 0).
- `blood lint` -> exit 0 (advisory lint entries are reported from workspace
  dependencies and existing harness code; no errors).
- `blood build procheiro_daemon.main` / `procheiro_client.main` -> `ok: built ...`.
- `procheiro-picker/build.sh` -> `picker built: bin/procheiro-picker`.
- `procheiro-picker/verify.sh` -> picker `blood check` ok, 31 tests passed, `0
  lint findings`, build ok, and `live smoke ok: layer-shell=procheiro overlay,
  typed query=git, event refresh=2, copy=id 1, image preview uploaded, layers
  cleaned up`, then `verify ok: check, test, lint, build, live smoke`.

## End-to-end acceptance

```sh
./scripts/acceptance.sh
```

Observed:

```text
acceptance ok: daemon/client/picker built, doctor passed, owner-only temp state/runtime, picker layer focus+search copied entry id=1, history intact, clear removed data and selection, graceful shutdown, host config unchanged
```

The script also checks `/proc/<pid>/fd` against `/proc/<pid>/net/{tcp,tcp6,udp,udp6,raw,raw6}`
while the daemon and picker are running to assert neither process holds an INET
socket.

Missing prerequisites exit non-zero; for example `BLOOD_CC=/nonexistent/wgpu-cc
./scripts/acceptance.sh` exits 2 with
`acceptance prerequisite missing: BLOOD_CC wrapper /nonexistent/wgpu-cc` before
starting any daemon or temporary work.

The existing daemon/picker live smoke scripts were also exercised:

- `procheiro-daemon/harness/live_daemon_smoke.sh` -> `live daemon smoke ok:
  captured id=1, CLI search/list, restored payload (27 bytes), clear removed
  live selection, sensitive skipped, graceful shutdown, host config unchanged`.
- `procheiro-daemon/harness/live_picker_daemon_smoke.sh` -> `live picker daemon
  smoke ok: image preview ready, search+copy, Ctrl+P pin, Delete delete, four
  clean closes, daemon shutdown, host config unchanged`.
- `procheiro-picker/live_smoke.sh` is run by `procheiro-picker/verify.sh` and
  passed as recorded above.

Clipboard-backed live checks (`scripts/acceptance.sh`,
`live_daemon_smoke.sh`, and `live_picker_daemon_smoke.sh`) use temporary
`HOME`/XDG state, runtime, config, and cache directories; the real clipboard is
used for the test payload and cleared on exit; host config (`~/.config/hypr`,
`~/.config/omarchy`, `~/.config/systemd/user`, and `~/.local/state/procheiro`)
is snapshotted before and after and must be unchanged.
`procheiro-picker/live_smoke.sh` (also run by `procheiro-picker/verify.sh`)
uses a fake daemon over a temporary Unix socket and temporary runtime/log
files, never reads or writes the real clipboard, and does not write host
configuration.

## Systemd user unit verification

Syntax check of the committed unit file with a temporary `HOME` containing the
built daemon so `%h/.local/bin/procheiro-daemon` resolves:

```sh
tmp=$(mktemp -d /tmp/opencode/proch-unit.XXXXXX)
mkdir -p "$tmp/.local/bin"
cp bin/procheiro-daemon "$tmp/.local/bin/procheiro-daemon"
HOME="$tmp" systemd-analyze --user verify packaging/systemd/procheiro-daemon.service
rm -rf "$tmp"
```

Observed exit status 0 with no diagnostics. Without an installed binary,
`systemd-analyze --user verify` reports the expected missing
`ExecStart` executable because `%h/.local/bin/procheiro-daemon` is not present.

Lifecycle verification on the host user manager uses a transient unit with the
unit's lifecycle/security properties (`Type=simple`, `Restart=on-failure`,
`RestartSec=1`, `UMask=0077`) and a unique transient
`RuntimeDirectory=proch22-verify`/`RuntimeDirectoryMode=0700`, plus temporary
`XDG_RUNTIME_DIR`, `XDG_STATE_HOME`, `XDG_CONFIG_HOME`, `HOME`, and
`XDG_CACHE_HOME`. The unique runtime directory name keeps stop from touching a
live `$XDG_RUNTIME_DIR/procheiro`; the committed unit's
`RuntimeDirectory=procheiro` directive is checked by
`systemd-analyze --user verify` above. Because the temporary runtime directory
is not the session runtime directory, the probe passes an absolute
`WAYLAND_DISPLAY` path to the live Wayland socket. Run this from the active
Hyprland session (the user manager must have `WAYLAND_DISPLAY` imported; the
service overrides the runtime/state/config/home paths with the temporary tree):

```sh
tmp=$(mktemp -d /tmp/opencode/proch22-systemd.XXXXXX)
mkdir -p "$tmp/state" "$tmp/config" "$tmp/home" "$tmp/cache" "$tmp/runtime"
chmod 700 "$tmp" "$tmp/state" "$tmp/config" "$tmp/home" "$tmp/cache" "$tmp/runtime"
case "$WAYLAND_DISPLAY" in
  /*) wayland_abs="$WAYLAND_DISPLAY" ;;
  *) wayland_abs="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/$WAYLAND_DISPLAY" ;;
esac
cleanup() {
  systemctl --user stop proch22-daemon-verify.service >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT
wait_socket() {
  i=0
  while [ ! -S "$tmp/runtime/procheiro/procheiro.sock" ] && [ "$i" -lt 100 ]; do
    sleep 0.05
    i=$((i + 1))
  done
  [ -S "$tmp/runtime/procheiro/procheiro.sock" ]
}
start_probe() {
  systemd-run --user --unit=proch22-daemon-verify --collect \
    --property=Type=simple --property=Restart=on-failure --property=RestartSec=1 \
    --property=RuntimeDirectory=proch22-verify --property=RuntimeDirectoryMode=0700 \
    --property=UMask=0077 \
    --setenv="WAYLAND_DISPLAY=$wayland_abs" \
    --setenv="XDG_RUNTIME_DIR=$tmp/runtime" \
    --setenv="XDG_STATE_HOME=$tmp/state" --setenv="XDG_CONFIG_HOME=$tmp/config" \
    --setenv="HOME=$tmp/home" --setenv="XDG_CACHE_HOME=$tmp/cache" \
    bin/procheiro-daemon
  wait_socket
}
start_probe
env XDG_RUNTIME_DIR="$tmp/runtime" XDG_STATE_HOME="$tmp/state" bin/procheiro-client status --json
env XDG_RUNTIME_DIR="$tmp/runtime" XDG_STATE_HOME="$tmp/state" bin/procheiro-client doctor
systemctl --user restart proch22-daemon-verify.service
wait_socket
env XDG_RUNTIME_DIR="$tmp/runtime" XDG_STATE_HOME="$tmp/state" bin/procheiro-client status --json
systemctl --user stop proch22-daemon-verify.service
start_probe
systemctl --user stop proch22-daemon-verify.service
```

Observed:

- Start: temporary runtime directory `$tmp/runtime/procheiro` mode `700`, socket
  mode `600`, state directory mode `700`; transient systemd runtime directory
  mode `700`; `procheiro-client status --json` reported daemon `0.1.0` protocol
  `1`; `procheiro-client doctor` reported `PASS wayland:
  ext-data-control-v1 available`, `PASS build_info`, and `doctor: all checks
  passed`.
- Restart: `systemctl --user restart` produced a new main PID; after
  `wait_socket`, the socket was recreated with mode `600` and
  `procheiro-client status --json` returned the same healthy status.
- Stop: the socket and lock were removed from `$tmp/runtime/procheiro`; the
  state directory and `history.db` were preserved; the transient
  `/run/user/1000/proch22-verify` runtime directory was removed.
- Start again and stop: same checks passed; `--collect` removed the transient
  unit after stop (`Unit proch22-daemon-verify.service could not be found.`),
  and the temporary tree (including the temporary `XDG_RUNTIME_DIR`) was
  removed by the cleanup trap. A real host `$XDG_RUNTIME_DIR/procheiro` was
  never created or deleted by this verification.

The committed unit was not installed or enabled under
`~/.config/systemd/user` for this verification, and no host service, symlink, or
config file was left behind. The unit is `Type=simple` with no `.socket` unit;
`RuntimeDirectory`/`UMask` and daemon socket binding produce owner-only modes.
