# Verification and acceptance notes

Commands and observed outcomes for the single-binary `procheiro`, systemd user
unit, and acceptance work.

`procheiro-dev` with no arguments defaults to `check` (safe headless checks).
`procheiro-dev live`, `procheiro-dev live-picker-daemon-smoke`, and
`procheiro-dev acceptance` intentionally open the picker layer on the live
Hyprland output and take keyboard focus; `live-daemon-smoke`,
`live-picker-daemon-smoke`, and `acceptance` use and clear the real clipboard
(not restored), and `live-hyprland-smoke` is a read-only host selection capture. Use
the invisible previews described at the end of this document for visual
inspection without appearing on the live session.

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

Observed in this windowless verification pass on NixOS 26.11 (Blood 0.0.24,
nixpkgs rev `a70507a5bf7d2cf17e49402ec3da4471a4d2867d`):

- `procheiro-dev check` -> core workspace `ok: check`, 162/162 tests,
  `ok: 0 lint findings`; package `ok: check`, 248/248 tests, compositor 6/6
  tests, `ok: 0 lint findings`; `procheiro checks ok`;
  `verify ok: core and procheiro checks`. No lint warning or advice diagnostics
  were emitted.
- `nix flake check /home/gec/.local/share/opencode/worktree/97dfb9/proch-60`
  -> `all checks passed!` (both `checks.x86_64-linux.core` and
  `checks.x86_64-linux.procheiro` built and passed in the sandbox; warning that
  incompatible aarch64-linux checks were omitted).
- `nix build /home/gec/.local/share/opencode/worktree/97dfb9/proch-60 -o /tmp/opencode/proch60-nix-result`
  -> built the `procheiro-0.3.0` derivation;
  `/tmp/opencode/proch60-nix-result/bin/procheiro --version` printed
  `procheiro 0.3.0`.
- `procheiro-dev gallery -o /tmp/opencode/proch60-gallery` -> rendered all 24
  manifest captures at their requested logical sizes and scales: 16 baseline
  `720x480` Scale1x PNGs (`01-empty` through `14-long-list`, `16-status-copied`,
  and `17-shortcuts`) plus 8 responsive PNGs (`320x280`, `360x600`, `480x320`,
  `1024x768`, `300x260`) and `25-720x480-scale2x-text.png` at physical
  `1440x960`, exit 0 (RADV warning only).
- `procheiro-dev preview -o /tmp/opencode/proch60-preview.png --size 320x280 --type git`
  -> printed `headless picker preview: /tmp/opencode/proch60-preview.png` and
  wrote a `320x280` PNG, exit 0.
- `procheiro-dev headless` -> `scripted compositor harness passed
  (dynamic seats, cancellation, device removal, MIME bounds on ext and wlr)`
  and `headless Wayland harness passed (ext and wlr protocol paths)`, exit 0.
- `git ls-files '*.sh' '*.py' '*.c' '*.h'` -> empty (no tracked shell, Python,
  or C source files).
- `procheiro-dev gallery` and `procheiro-dev build --gallery` read
  `procheiro/picker/gallery_manifest.tsv`, require the manifest capture count
  and each PNG's logical-size-times-scale pixel dimensions, and fail if a
  manifest capture is missing. Normal `blood test procheiro` keeps the gallery
  test early-returning when `PROCHEIRO_GALLERY_OUT` is unset.
- The package tests require a short `TMPDIR` (the dev shell sets `/tmp`);
  nested test Unix socket paths exceed the 108-byte `sun_path` limit under
  longer temp roots.

Contract tests in the package cover responsive layout modes and resize state,
all 24 manifest copy-inventory states, zero borders with the one registered card
shadow, state cue/no-bar grammar, focus retention and keyboard ownership,
rendered-pair contrast and the fixed built-in palette, Geist/built-in fonts,
full/reduced/instant motion ticks and interruption, idle zero active ticks,
warm-frame zero allocations, and image decode resize/coalescing/stale outcomes.

## End-to-end acceptance

```sh
procheiro-dev acceptance
```

Not executed in this environment: the visible-layer and keyboard-focus
constraint intentionally skipped `procheiro-dev acceptance`. The removed
`scripts/acceptance.sh` shell workflow (superseded by this Blood command) had
previously produced an `acceptance ok:` line; that historical observation
belongs to the removed shell script, not to the current Blood command. The new
command is statically reviewed as parity with that workflow and its shared
harness helpers are covered by unit tests, but its live Hyprland path was not
run here.

The subcommand starts with no pre-started server and exercises first-use auto-start
through `procheiro doctor`: exactly one `Starting background server...` line on
stderr, all doctor checks passing, owner-only runtime/state/socket/database
modes, and silent JSON reuse. It also checks `/proc/<pid>/fd` against
`/proc/<pid>/net/{tcp,tcp6,udp,udp6,raw,raw6}` while the auto-started server and
picker are running to assert neither process holds an INET socket. Its picker
startup trace check requires layer-shell, `contrast_ok=true`,
`font_set=geist|builtin`, the resolved `motion=full|reduced|instant`,
`rendered_pairs=ok`, and nonzero logical and physical width/height fields.
Live acceptance and layer-showing smoke subcommands remain opt-in visible/focus
checks; `live-daemon-smoke` opens no layer, and `live-daemon-smoke`,
`live-picker-daemon-smoke`, and `acceptance` use and clear the real clipboard
(not restored); `live-hyprland-smoke` only reads the host selection.

By static review of the Blood preflight, missing prerequisites exit non-zero;
for example `BLOOD_CC=/nonexistent/wgpu-cc procheiro-dev acceptance` exits 2
with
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

Automated Blood tests (248 total in the single package, plus 162 in the core and
developer-tool workspace, including live harness helper coverage) cover reuse
without spawn, detached spawn with bounded Status polling, concurrent fresh
starts converging on one server, early lock-loss race tolerance, bounded failure
reasons from early exit/stderr, timeout without hanging, human notice vs JSON
silence, doctor auto-start with all checks, protocol/daemon-rejected errors
never triggering auto-start, picker auto-start/failure without stderr notice,
and `serve` never spawning.

The removed shell live harnesses (`procheiro/harness/live_*_smoke.sh`) had
previously been run with `PROCHEIRO_BIN=bin/procheiro`; those observations
belong to the removed shell workflows, not to the new Blood
`procheiro-dev` commands. In this windowless pass the new live smoke commands
and acceptance were not executed; they are static parity ports with helper unit
test coverage:

- `procheiro-dev live-daemon-smoke` opens no layer but uses and clears the real
  clipboard; it starts with no pre-started server, checks the one-line human
  startup notice, silent JSON reuse, doctor reuse (exit 0), a second foreground
  `serve` rejected by the lock without replacing or spawning another server,
  two concurrent fresh JSON clients converging on one server, a bounded startup
  failure reason (exit 3 human and JSON, one human notice, valid JSON error with
  no notice), capture/search/list/copy/restore, clear, sensitive skip, graceful
  server shutdown, and host config unchanged.
- `procheiro-dev live-picker-daemon-smoke` opens the picker layer/takes focus
  and uses the real clipboard; it verifies picker auto-start without notice,
  image preview ready, search+copy, Ctrl+P pin, Delete delete, layer cleanup,
  and startup failure opened unavailable status with a bounded reason.
- `procheiro-dev live` opens the picker layer/takes focus and never touches the
  real clipboard; it checks a valid picker startup trace (layer-shell, contrast,
  font, motion, and logical/physical size), then checks typed query,
  Changed-event refresh, copy id 1, image preview upload, and layer cleanup.
- `procheiro-dev live-hyprland-smoke` opens no layer and is a read-only capture:
  it skips with exit 0 when the host clipboard has no readable selection and
  otherwise compares captured bytes and offer types without writing the host
  selection.
- `procheiro-dev headless` observed in this pass: scripted compositor phase ->
  `scripted compositor harness passed (dynamic seats, cancellation, device
  removal, MIME bounds on ext and wlr)`; Sway phase -> `headless Wayland
  harness passed (ext and wlr protocol paths)`.
- These Wayland shim harnesses build the same single `bin/procheiro` binary and
  invoke its test-only shim harness mode (`PROCHEIRO_HARNESS_MODE=1`); the
  scripted compositor harness also builds the Blood `procheiro-compositor`
  package and neither harness compiles C protocol bindings.

Clipboard-backed live checks (`procheiro-dev acceptance`,
`procheiro-dev live-daemon-smoke`, and
`procheiro-dev live-picker-daemon-smoke`)
use temporary `HOME`/XDG state, runtime, config, and cache directories; the real
clipboard is used for the test payload and cleared on exit; host config
(`~/.config/hypr`, `~/.config/systemd/user`, and
`~/.local/state/procheiro`) is snapshotted before and after and must be
unchanged. `procheiro-dev live` uses a fake server over a temporary Unix socket,
temporary runtime/log files, and private state, never reads or writes the real
clipboard, and does not write host configuration.

## Systemd user unit verification

These systemd unit observations were recorded in an earlier verification pass
and were not re-run in this windowless harness pass.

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

Observed with NixOS 26.11 (Blood 0.0.24) in the dev shell during this windowless
pass:

- `procheiro-dev gallery -o /tmp/opencode/proch60-gallery` rendered all 24
  captures from `procheiro/picker/gallery_manifest.tsv`: 16 baseline `720x480`
  Scale1x PNGs (`01-empty` through `14-long-list`, `16-status-copied`, and
  `17-shortcuts`, including list, query, filters, regex error, preview
  failure/hidden, unavailable daemon, image loading/decoding/failed/ready,
  long-list, copied-status, and the Shortcuts sheet) plus 8 responsive captures
  at `320x280` (grid text and preview sheet), `360x600` (stacked text),
  `480x320` (collapsed short), `1024x768` (side text and image), `300x260`
  (trigger fallback), and `720x480` Scale2x text (physical `1440x960`), exit 0
  (RADV warning only). The
  gallery test asserts layout facts, node bounds, focus, selection, scroll
  preservation, zero borders, copy inventory rows, and each PNG's requested
  logical-size-times-scale dimensions; no pixel goldens are used. Old PNGs in
  the output directory are cleared first, and `procheiro-dev gallery` reads the
  manifest to require its count and each capture's physical pixel dimensions.
  The gallery test runs with `WAYLAND_DISPLAY`, `DISPLAY`, and
  `HYPRLAND_INSTANCE_SIGNATURE` unset and creates no layer on Hyprland.
- `procheiro-dev preview -o /tmp/opencode/proch60-preview.png --size 320x280 --type git`
  exited 0, printed `headless picker preview:
  /tmp/opencode/proch60-preview.png`, and wrote a `320x280` PNG showing the
  filtered picker with the fake daemon preview on a contrasting slate backdrop
  (so the transparent card margin and exterior shadow are visible). It runs
  Sway with `WLR_BACKENDS=headless`, `WLR_RENDERER=pixman`,
  `WLR_HEADLESS_OUTPUTS=1`, scale 1, and `WLR_LIBINPUT_NO_DEVICES=1`, waits for
  the initial search request and the post-typing search request, and leaves no
  `sway` or fake-daemon process running. Its startup trace reports `font_set`,
  `motion=full`, `rendered_pairs=ok`, and requested logical/physical size;
  invalid or mismatched size options are covered by helper tests.
- `procheiro-dev headless` passed both the scripted compositor harness and the
  headless Wayland harness.
- All of these checks are windowless: no live Hyprland layer or clipboard
  command was run in this pass, and no visible window was spawned. Temporary
  headless directories were removed on exit.
