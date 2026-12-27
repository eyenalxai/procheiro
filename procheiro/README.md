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
- `build.sh` / `verify.sh` – isolated workspace builder and safe check/preview front door, driven by the repository Nix flake (`nix develop`, `nix build`, `nix flake check`, `nix run .#<app>`).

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

The repository Nix flake pins the Blood v0.0.24 source, compiler wrapper,
wgpu-native v29, UI libraries, and headless tools. Enter the dev shell first:

```sh
nix develop
```

Then use the safe default checks (core and single-package check/test/lint, no
window or clipboard access):

```sh
./procheiro/verify.sh
```

Build the binary, render previews, and run isolated harnesses:

```sh
./procheiro/verify.sh build -o bin/procheiro
./procheiro/verify.sh gallery -o bin/ui-gallery
./procheiro/verify.sh preview -o bin/picker-preview.png --type git
./procheiro/verify.sh headless
```

Or from outside the shell:

```sh
nix build
nix flake check
```

`build.sh` assembles the isolated temporary workspace from the repo's
`procheiro-core`/`procheiro` plus the pinned Blood source packages at
`BLOOD_SRC` (`pkg/abi`, `pkg/color`, `pkg/gpu`, `pkg/motion`, `pkg/ui`,
`pkg/toml`, optional `pkg/verify`), compiles with `BLOOD_CC`, and links the
UI/wgpu-native stack and Wayland data-control shim. `--check` runs package
checks only, `--verify` adds a build, and `--gallery` renders the gallery.
Outside Nix, set `BLOOD_SRC` and `BLOOD_CC` explicitly; no per-user wrapper
paths are assumed.

Root workspace commands (`blood check`, `blood test`, `blood lint`) cover only
`procheiro-core`; `verify.sh check` runs those and the package checks. The
`live` and `acceptance` subcommands and the live smoke scripts intentionally
open the picker layer on live Hyprland and take keyboard focus; `acceptance`
uses and clears the real clipboard. `harness/live_smoke.sh` can be run directly
(or via `verify.sh live`); it uses a fake server over a temporary Unix socket
and a temporary `XDG_RUNTIME_DIR`, never touches the clipboard, launches
`procheiro` with no arguments, verifies the Overlay layer, types `git` with
`wtype`, verifies search and `Changed`-event refresh, presses Enter to copy id
1, checks the image preview decode/upload trace, and verifies layer cleanup.
The fake server speaks the shared newline-JSON protocol and parses the same
typed filter tokens.

## Invisible UI previews

Use these paths for visual inspection without appearing on the live Hyprland
session or modifying the live clipboard, daemon, configuration, or user state:

```sh
# Gallery states rendered offscreen -> bin/ui-gallery/*.png
./procheiro/harness/render_ui_gallery.sh

# Real picker with fake fixtures in isolated headless Sway -> bin/picker-preview.png
./procheiro/harness/headless_picker_preview.sh -o bin/picker-preview.png --type git
```

`render_ui_gallery.sh` delegates to `build.sh --gallery` (or
`verify.sh gallery`), which clears old PNGs, runs the opt-in
`picker/gallery_tests.blood` test in the isolated workspace, renders 16 720x480
states through `.Headless`, `present_offscreen`, and `Window.screenshot`, and
verifies 16 PNGs were produced. `headless_picker_preview.sh` uses an isolated
headless Sway compositor (`WLR_BACKENDS=headless`, `WLR_RENDERER=pixman` by
default, pinned scale 1, `WLR_HEADLESS_OUTPUTS=1`), the fake daemon over a
private runtime socket, and `grim`; it waits for the picker's initial search
request before capturing. Both need the dev shell toolchain (`nix develop`) or
`PROCHEIRO_BIN` for previews; neither opens a window on the live session.
