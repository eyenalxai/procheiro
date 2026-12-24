# Procheiro package

Single-binary Procheiro package (`procheiro.main`) built with Blood, `pkg/ui`, and
the Wayland data-control shim. With no arguments it opens the layer-shell clipboard
history picker; `serve` runs the foreground clipboard server; other arguments use
the CLI command surface. Every client invocation, including `doctor` and the picker,
reuses a running server or auto-starts `procheiro serve` detached in the background.

## Structure

- `main.blood` – entry dispatch: no arguments picks the picker mode, `serve` selects
  the server mode, and every other invocation parses and runs the CLI.
- `client/` – CLI schema (`cli.blood`), execution and exit codes (`runner.blood`),
  IPC helpers (`ipc.blood`), background-server ensure/auto-start lifecycle
  (`ensure.blood`), redacted output formats (`format.blood`), and doctor
  diagnostics (`doctor.blood`).
- `daemon/` – server mode entry and event loop (`serve.blood`), Wayland data-control
  shim (`shim.c`, `shim.h`, `wayland_shim.blood`, checked-in protocol bindings), capture
  and restore state machine (`clipboard.blood`, `session.blood`, `backend.blood`),
  storage/router/policy wiring (`runtime.blood`), source app-id attribution
  (`app_id.blood`), and the Wayland harness entry (`harness.blood`).
- `picker/` – picker mode run loop (`run.blood`), state model (`state.blood`), static
  `pkg/ui` view tree (`draw.blood`), Omarchy theme tokens and contrast validation
  (`theme.blood`), base64 PNG preview decode/resampling (`preview.blood`, `preview_worker.blood`),
  and the persistent Unix-socket client (`client.blood`).
- `harness/` – live Hyprland smokes, the picker fake-server smoke and fake server,
  Wayland compositor harnesses, and `regen_wayland_bindings.sh`. The compositor
  harnesses build the same single binary and invoke its test-only shim harness
  mode (`PROCHEIRO_HARNESS_MODE=1`).
- `build.sh` / `verify.sh` – isolated workspace build and verification scripts.

The picker draws a static 720×480 `FloatingPanel` with exclusive keyboard on the
Overlay layer, no open/close or list motion, a search field, typed filter chips, a
virtualized history list, an offline preview pane, and a status footer. If the server
socket is unavailable, the picker starts `procheiro serve` detached, waits with
bounded readiness polling, and connects; if startup fails, it still opens with its
unavailable status and the bounded startup failure reason.

## Search and filters

The picker reuses `procheiro_core.SearchCaseMode` and
`procheiro_core.SearchPatternMode` (`Fuzzy` default, `Regex` explicit) and sends
`Command.Search { query, limit, pattern_mode, case_mode }` over the shared protocol.
The filter chips narrow the local list immediately and inject only the settled
PROCH-17 grammar token into the outgoing search query:

| Chip | Token | Local match | Server token |
| --- | --- | --- | --- |
| All | — | all entries | none |
| Pinned | `is:pinned` | `entry.pinned` | `is:pinned` |
| Text | `type:text` | `kind is Text` | `type:text` |
| Links | `type:url` | `kind is Url` | `type:url` |
| Images | `type:image` | `kind is Image` | `type:image` |
| Files | `type:file` | `kind is File` | `type:file` |

A free-text query is appended after the token (for example `is:pinned note`); the
picker invents no additional filter syntax. `Ctrl+R` toggles fuzzy/regex and `Ctrl+I`
cycles smart/sensitive/insensitive case mode.

## Preview behavior

- `Ctrl+/` hides or shows the preview pane.
- Hiding an image preview releases the uploaded image and drops the upload state back
  to `ImageNeedDecode`; showing it again queues a fresh decode job instead of reusing
  the released upload. In-flight or stale decode outcomes are ignored by job and
  entry id.
- Image decoding/resampling runs on the background worker task, not in drawing,
  key handling, or image upload. Uploads happen on the main loop once a decoded
  result is accepted.
- Preview fetches are offline: URLs render local title/URL text without network
  metadata or favicons.

## Verification

The installed Blood 0.0.19 cannot compile the external fetched `ui` package C sources
because of `-fno-gnu-inline-asm` / header path confinement. The committed
`build.sh` therefore assembles a temporary workspace from the repo's
`procheiro-core`/`procheiro` plus a local Blood checkout's `pkg/ui`, `pkg/abi`, and
`pkg/toml`, compiles with the `BLOOD_CC` wrapper (`$HOME/.local/bin/wgpu-cc`), links
both the UI/wgpu-native stack and the Wayland data-control shim, and writes the
requested output binary:

```sh
BLOOD_SRC=/home/ulezot/Projects/other/blood \
BLOOD_CC="$HOME/.local/bin/wgpu-cc" \
./procheiro/build.sh -o bin/procheiro
```

`verify.sh` uses `build.sh --verify` to also run check, tests, and lint for the
single package before running the live smoke:

```sh
BLOOD_SRC=/home/ulezot/Projects/other/blood \
BLOOD_CC="$HOME/.local/bin/wgpu-cc" \
./procheiro/verify.sh
```

Root workspace commands (`blood check`, `blood test`, `blood lint`) cover only
`procheiro-core` because of this compiler limitation. See the repository root
`README.md` for full build, packaging, systemd unit, acceptance, and operating
documentation.

`harness/live_smoke.sh` can also be run directly. It uses the same `BLOOD_SRC` default
(`/home/ulezot/Projects/other/blood`; override `BLOOD_SRC` and `BLOOD_CC` for
another checkout) or `PROCHEIRO_BIN` for a prebuilt binary, a fake server over a
temporary Unix socket, and a temporary `XDG_RUNTIME_DIR` (`PROCHEIRO_LIVE_TMP`
and `PROCHEIRO_BUILD_TMP` override temporary paths). It launches `procheiro` with no
arguments, verifies the Overlay layer appears, types `git` with `wtype`, verifies
search and `Changed`-event refresh, presses Enter to copy id 1, runs a second picker
to select the image entry and verify background decode/upload (`picker: image ready`),
and checks each picker exits and removes its layer. The fake server speaks the shared
newline-JSON protocol and parses the same typed filter tokens; it never touches the
host clipboard or writes host configuration. Live smoke prerequisites are an active
Hyprland/Wayland session with `hyprctl`, `wtype`, and `python3`.

`verify.sh`, `scripts/acceptance.sh`, and the live smoke scripts intentionally
open the picker layer on the live Hyprland output and take keyboard focus; use
the windowless previews below for visual inspection.

## Windowless UI previews

Use these paths for visual inspection without opening a window on the live
Hyprland session:

```sh
# Deterministic picker states rendered offscreen -> bin/ui-gallery/*.png
./procheiro/harness/render_ui_gallery.sh

# Real picker with fake fixtures in isolated headless Sway -> bin/picker-preview.png
./procheiro/harness/headless_picker_preview.sh -o bin/picker-preview.png --type git
```

`render_ui_gallery.sh` delegates to `build.sh --gallery`, which runs the opt-in
`picker/gallery_tests.blood` test in the isolated workspace recipe from
`build.sh`; it needs `blood`, `BLOOD_SRC`, and `BLOOD_CC`, uses no display or
daemon, and leaves normal `blood test procheiro` unchanged when
`PROCHEIRO_GALLERY_OUT` is unset. `headless_picker_preview.sh`
uses an isolated headless Sway compositor with `WLR_RENDERER=gles2`, the fake
daemon over a private runtime socket, and `grim`; it requires `sway`, `grim`,
`wtype`, `python3`, and either `PROCHEIRO_BIN` or the build prerequisites.
Neither script opens a window or modifies the live clipboard, daemon,
configuration, or user state.
