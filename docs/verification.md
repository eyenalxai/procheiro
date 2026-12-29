# Verification and acceptance notes

Commands and observed outcomes for the single-binary `procheiro`, systemd user
unit, and acceptance work.

`procheiro-dev` with no arguments defaults to `check` (safe headless checks).
The live smoke subcommands (`procheiro-dev live`, `live-daemon-smoke`,
`live-picker-daemon-smoke`, `live-hyprland-smoke`) and `procheiro-dev acceptance`
intentionally open the picker layer on the live Hyprland output and take keyboard
focus. Use the invisible previews described at the end of this document for
visual inspection without appearing on the live session.

## Fresh build and headless checks from a clean copy

Enter the Nix dev shell (`nix develop`) or use the flake outputs directly:

```sh
nix flake check
procheiro-dev check
procheiro-dev gallery -o /tmp/proch-gallery
procheiro-dev preview -o /tmp/proch-picker-preview.png --type git
procheiro-dev preview --size 320x280 -o /tmp/proch-picker-preview-320.png
procheiro-dev headless
```

Observed on NixOS 26.11 (Blood 0.0.24, Clang 21.1.8, nixpkgs rev
`a70507a5bf7d2cf17e49402ec3da4471a4d2867d`, Hyprland 0.57.2, Mesa/RADV):

- `nix flake check` -> both `checks.x86_64-linux.core` and
  `checks.x86_64-linux.procheiro` built and passed in the sandbox: core workspace
  160 passed, package 256 + compositor 6 passed, `0 lint findings`.
- `nix build` -> built `procheiro 0.3.0`; `nix run .# -- --version` printed
  `procheiro 0.3.0`.
- `procheiro-dev check` -> core workspace `ok: check`, 160/160 tests,
  `0 lint findings`; package `ok: check`, 256/256 tests, `0 lint findings`;
  `verify ok: core and procheiro checks`.
- `procheiro-dev gallery -o /tmp/...` -> 25 manifest captures at their
  requested logical sizes and scales: 17 baseline `720x480` Scale1x PNGs
  (`01-empty` through `17-shortcuts`) plus 8 responsive PNGs (`320x280`,
  `360x600`, `480x320`, `1024x768`, `300x260`) and
  `25-720x480-scale2x-text.png` at physical `1440x960`, exit 0 (RADV warning
  only).
- `procheiro-dev preview -o /tmp/... --type git` -> `720x480` PNG,
  exit 0; startup trace reports `font_set`, `motion=full`,
  `rendered_pairs=ok`, `logical_w=720 logical_h=480 physical_w=720 physical_h=480`.
  `--size 320x280` produced a `320x280` PNG; invalid sizes such as `0x480`,
  `720X480`, or `--width` without `--height` failed usage with exit 2.
- `procheiro-dev headless` -> `scripted compositor harness passed
  (dynamic seats, cancellation, device removal, MIME bounds on ext and wlr)`
  and `headless Wayland harness passed (ext and wlr protocol paths)`.
- `procheiro-dev gallery` and `procheiro-dev build --gallery` read
  `procheiro/picker/gallery_manifest.tsv`, require the manifest capture count
  and each PNG's logical-size-times-scale pixel dimensions, and fail if a
  manifest capture is missing. Normal `blood test procheiro` keeps the gallery
  test early-returning when `PROCHEIRO_GALLERY_OUT` is unset.
- The package tests require a short `TMPDIR` (the dev shell sets `/tmp`);
  nested test Unix socket paths exceed the 108-byte `sun_path` limit under
  longer temp roots.

Contract tests in the package cover responsive layout modes and resize state,
all 25 manifest copy-inventory states, zero borders with the one registered card
shadow, state cue/no-bar grammar, focus retention and keyboard ownership,
rendered-pair contrast and theme fallback, Geist/built-in fonts,
full/reduced/instant motion ticks and interruption, idle zero active ticks,
warm-frame zero allocations, and image decode resize/coalescing/stale outcomes.

## End-to-end acceptance

```sh
procheiro-dev acceptance
```

Observed `acceptance ok:` output:

```text
acceptance ok: procheiro built, doctor auto-started server with one notice, owner-only temp state/runtime, no INET sockets, picker launched with no args focused search and copied entry id=1, history intact, clear removed data and selection, graceful shutdown, host config unchanged
```

The subcommand starts with no pre-started server and exercises first-use auto-start
through `procheiro doctor`: exactly one `Starting background server...` line on
stderr, all doctor checks passing, owner-only runtime/state/socket/database
modes, and silent JSON reuse. It also checks `/proc/<pid>/fd` against
`/proc/<pid>/net/{tcp,tcp6,udp,udp6,raw,raw6}` while the auto-started server and
picker are running to assert neither process holds an INET socket. Its picker
startup trace check requires layer-shell, theme source, `contrast_ok=true`,
`font_set=geist|builtin`, the resolved `motion=full|reduced|instant`,
`rendered_pairs=ok`, and nonzero logical and physical width/height fields.
Live acceptance and smoke subcommands keep their visible-layer/focus intent and
remain opt-in checks.

Missing prerequisites exit non-zero; for example `BLOOD_CC=/nonexistent/wgpu-cc
procheiro-dev acceptance` exits 2 with
`acceptance prerequisite missing: BLOOD_CC wrapper /nonexistent/wgpu-cc is not executable`
before starting any server or temporary work. When `PROCHEIRO_BIN` is unset,
the preflight also checks `procheiro-dev` (or an executable
`PROCHEIRO_DEV_BIN`) and exits 2 before creating temporary state. A supplied
prebuilt `PROCHEIRO_BIN` is validated as executable in the same preflight
(exiting 2 before temporary state) while skipping the
`blood`/`BLOOD_SRC`/`BLOOD_CC` checks for the acceptance and live daemon/picker
smoke subcommands; `procheiro-dev live` still requires `procheiro-dev` (or
`PROCHEIRO_DEV_BIN`) for `fake-daemon` even with `PROCHEIRO_BIN`.

## Auto-start lifecycle verification

Automated Blood tests (256 total in the single package, plus 160 in the core and
developer-tool workspace, including live harness helper coverage) cover reuse without
spawn, detached spawn with bounded Status polling, concurrent fresh starts
converging on one server, early lock-loss race tolerance, bounded failure
reasons from early exit/stderr, timeout without hanging, human notice vs JSON
silence, doctor auto-start with all checks, protocol/daemon-rejected errors
never triggering auto-start, picker auto-start/failure without stderr notice,
and `serve` never spawning.

Live smoke subcommands were exercised with `PROCHEIRO_BIN=bin/procheiro`:

- `procheiro-dev live-daemon-smoke` -> `live server smoke ok: first-use
  human auto-start notice, JSON reuse silence, doctor passed, second serve
  rejected by lock, captured id=1, CLI search/list, restored payload (27 bytes),
  clear removed live selection, sensitive skipped, graceful auto-started server
  shutdown, concurrent JSON starts converged on one server, startup failure
  bounded exit 3, host config unchanged`. This run starts with no pre-started
  server, then covers the one-line human startup notice, silent JSON reuse, a
  second foreground `serve` rejected by the lock without replacing or spawning
  another server, two concurrent fresh JSON clients converging on one server,
  and a blocked state path producing a bounded startup failure reason (exit 3
  human and JSON, one human notice, valid JSON error with no notice).
- `procheiro-dev live-picker-daemon-smoke` -> `live picker server smoke
  ok: picker auto-started server without notice and server persisted, image
  preview ready, search+copy, Ctrl+P pin, Delete delete, four clean closes,
  startup failure opened unavailable status with bounded reason, server
  shutdown, host config unchanged`.
- `procheiro-dev live` -> `live smoke ok: layer-shell=procheiro overlay, typed
  query=git, event refresh=2, copy=id 1, image preview uploaded, layers cleaned up`.
- `procheiro-dev live-hyprland-smoke` skips with exit 0 when the host clipboard
  has no readable selection and otherwise compares captured bytes and offer
  types without writing the host selection.
- `procheiro-dev headless` scripted compositor phase -> `scripted compositor harness
  passed (dynamic seats, cancellation, device removal, MIME bounds on ext and
  wlr)`.
- `procheiro-dev headless` Sway phase -> `headless Wayland harness passed (ext
  and wlr protocol paths)`.
- These Wayland shim harnesses build the same single `bin/procheiro` binary and
  invoke its test-only shim harness mode (`PROCHEIRO_HARNESS_MODE=1`); the
  scripted compositor harness also builds the Blood `procheiro-compositor`
  package and neither harness compiles C protocol bindings.

Clipboard-backed live checks (`procheiro-dev acceptance`,
`procheiro-dev live-daemon-smoke`, and `procheiro-dev live-picker-daemon-smoke`)
use temporary `HOME`/XDG state, runtime, config, and cache directories; the real
clipboard is used for the test payload and cleared on exit; host config
(`~/.config/hypr`, `~/.config/omarchy`, `~/.config/systemd/user`, and
`~/.local/state/procheiro`) is snapshotted before and after and must be
unchanged. `procheiro-dev live` uses a fake server over a temporary Unix socket
and temporary runtime/log files, never reads or writes the real clipboard, and
does not write host configuration.

## Systemd user unit verification

Syntax check of the committed unit file with a temporary `HOME` containing the
built single binary so `%h/.local/bin/procheiro` resolves:

```sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/proch-unit.XXXXXX")
mkdir -p "$tmp/.local/bin"
cp bin/procheiro "$tmp/.local/bin/procheiro"
HOME="$tmp" systemd-analyze --user verify packaging/systemd/procheiro.service
rm -rf "$tmp"
```

Observed exit status 0 with no diagnostics. Without an installed binary,
`systemd-analyze --user verify` reports the expected missing `ExecStart`
executable because `%h/.local/bin/procheiro` is not present.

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
tmp=$(mktemp -d "${TMPDIR:-/tmp}/proch22-systemd.XXXXXX")
mkdir -p "$tmp/state" "$tmp/config" "$tmp/home" "$tmp/cache" "$tmp/runtime"
chmod 700 "$tmp" "$tmp/state" "$tmp/config" "$tmp/home" "$tmp/cache" "$tmp/runtime"
case "$WAYLAND_DISPLAY" in
  /*) wayland_abs="$WAYLAND_DISPLAY" ;;
  *) wayland_abs="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/$WAYLAND_DISPLAY" ;;
esac
cleanup() {
  systemctl --user stop proch22-server-verify.service >/dev/null 2>&1 || true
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
  systemd-run --user --unit=proch22-server-verify --collect \
    --property=Type=simple --property=Restart=on-failure --property=RestartSec=1 \
    --property=RuntimeDirectory=proch22-verify --property=RuntimeDirectoryMode=0700 \
    --property=UMask=0077 \
    --setenv="WAYLAND_DISPLAY=$wayland_abs" \
    --setenv="XDG_RUNTIME_DIR=$tmp/runtime" \
    --setenv="XDG_STATE_HOME=$tmp/state" --setenv="XDG_CONFIG_HOME=$tmp/config" \
    --setenv="HOME=$tmp/home" --setenv="XDG_CACHE_HOME=$tmp/cache" \
    bin/procheiro serve
  wait_socket
}
start_probe
env XDG_RUNTIME_DIR="$tmp/runtime" XDG_STATE_HOME="$tmp/state" bin/procheiro status --json
env XDG_RUNTIME_DIR="$tmp/runtime" XDG_STATE_HOME="$tmp/state" bin/procheiro doctor
systemctl --user restart proch22-server-verify.service
wait_socket
env XDG_RUNTIME_DIR="$tmp/runtime" XDG_STATE_HOME="$tmp/state" bin/procheiro status --json
systemctl --user stop proch22-server-verify.service
start_probe
systemctl --user stop proch22-server-verify.service
```

Observed:

- Start: temporary runtime directory `$tmp/runtime/procheiro` mode `700`, socket
  mode `600`, state directory mode `700`; transient systemd runtime directory
  mode `700`; `procheiro status --json` reported daemon `0.3.0` protocol `1`;
  `procheiro doctor` reported `PASS wayland: ext-data-control-v1 available`,
  `PASS build_info`, and `doctor: all checks passed`.
- Restart: `systemctl --user restart` produced a new main PID; after
  `wait_socket`, the socket was recreated with mode `600` and
  `procheiro status --json` returned the same healthy status.
- Stop: the socket and lock were removed from `$tmp/runtime/procheiro`; the
  state directory and `history.db` were preserved; the transient
  `/run/user/1000/proch22-verify` runtime directory was removed.
- Start again and stop: same checks passed; `--collect` removed the transient
  unit after stop (`Unit proch22-server-verify.service could not be found.`),
  and the temporary tree (including the temporary `XDG_RUNTIME_DIR`) was
  removed by the cleanup trap. A real host `$XDG_RUNTIME_DIR/procheiro` was
  never created or deleted by this verification.

The committed unit was not installed or enabled under
`~/.config/systemd/user` for this verification, and no host service, symlink, or
config file was left behind. The unit is `Type=simple` with no `.socket` unit;
`RuntimeDirectory`/`UMask` and server socket binding produce owner-only modes.

## Invisible UI previews

Render and inspect picker states without appearing on the live Hyprland session.
Visual inspection stays windowless; use the manifest gallery and isolated
headless preview only:

```sh
procheiro-dev gallery -o /tmp/proch-gallery
procheiro-dev preview -o /tmp/proch-picker-preview.png --type git
procheiro-dev preview --size 320x280 -o /tmp/proch-picker-preview-320.png
procheiro-dev preview --width 1024 --height 768 --key F1 -o /tmp/proch-picker-preview-1024.png
```

Observed with NixOS 26.11 (Blood 0.0.24, Clang 21.1.8) in the dev shell:

- `procheiro-dev gallery -o /tmp/proch-gallery` rendered all 25 captures
  from `procheiro/picker/gallery_manifest.tsv`: 17 baseline `720x480` Scale1x
  PNGs (`01-empty` through `17-shortcuts`, including list, query, filters, regex
  error, preview failure/hidden, unavailable daemon, image
  loading/decoding/failed/ready, long-list, light-theme, copied-status, and the
  Shortcuts sheet) plus 8 responsive captures at `320x280` (grid text and
  preview sheet), `360x600` (stacked text), `480x320` (collapsed short),
  `1024x768` (side text and image), `300x260` (trigger fallback), and
  `720x480` Scale2x text (physical `1440x960`). The gallery test asserts layout
  facts, node bounds, focus, selection, scroll preservation, zero borders, copy
  inventory rows, and each PNG's requested logical-size-times-scale dimensions;
  no pixel goldens are used. Old PNGs in the output directory are cleared
  first, and `procheiro-dev gallery` reads the manifest to require its count and
  each capture's physical pixel dimensions. The gallery test runs with
  `WAYLAND_DISPLAY`, `DISPLAY`, and `HYPRLAND_INSTANCE_SIGNATURE` unset and
  creates no layer on Hyprland.
- `procheiro-dev preview -o /tmp/proch-picker-preview.png --type git`
  -> `headless picker preview: ...` and a `720x480` PNG showing the filtered
  picker with the fake daemon preview on a contrasting slate backdrop (so the
  transparent card margin and exterior shadow are visible); the startup trace
  reports `font_set`, `motion=full`, `rendered_pairs=ok`, and requested
  logical/physical size. It runs Sway with `WLR_BACKENDS=headless`,
  `WLR_RENDERER=pixman`, `WLR_HEADLESS_OUTPUTS=1`, scale 1, and
  `WLR_LIBINPUT_NO_DEVICES=1`, waits for the initial search request and the
  post-typing search request, and leaves no `sway` or fake-daemon process
  running. `--size 320x280` produced a `320x280` PNG; invalid or mismatched
  size options exited 2 with usage.
- `procheiro-dev headless` passed both the scripted compositor harness
  and the headless Wayland harness.
- Hyprland layers/clients were unchanged during both preview paths; the live
  clipboard and `~/.local/state/procheiro` were not used. Temporary headless
  directories were removed on exit.
