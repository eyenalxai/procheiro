# Procheiro package

Single-binary Procheiro package (`procheiro.main`) built with Blood, `pkg/ui`, and
the Blood FFI Wayland data-control client. With no arguments it opens the layer-shell clipboard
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
  client (`wayland_shim.blood`, shared `procheiro-wayland` tables), capture
  and restore state machine (`clipboard.blood`, `session.blood`, `backend.blood`),
  storage/router/policy wiring (`runtime.blood`), source app-id attribution
  (`app_id.blood`), and the Wayland harness entry (`harness.blood`).
- `picker/` – responsive motion-enabled picker mode run loop (`run.blood`), state
  model (`state.blood`), `pkg/ui` view tree (`draw.blood`), viewport layout policy
  (`layout.blood`), motion tokens/runtime (`motion.blood`), visual and radius tokens
  (`visual.blood`), settled copy and per-gallery-state copy inventory (`copy.blood`),
  initial/env sizing (`window_size.blood`), Geist font registration (`fonts.blood`),
  measured filter metrics (`filter_metrics.blood`), text fitting (`text_fit.blood`),
  Omarchy theme tokens and OKLCH rendered-pair validation (`theme.blood`), base64 PNG
  preview decode/resampling (`preview.blood`, `preview_worker.blood`), gallery manifest
  and fixtures (`gallery_manifest.tsv`, `gallery_fixtures.blood`), and the persistent
  Unix-socket client (`client.blood`).
- `harness/` – live Hyprland smokes, the picker fake-server smoke and fake server,
  headless preview/gallery runners, and Wayland compositor harnesses. The
  headless compositor harnesses build the same single binary and invoke its
  test-only shim harness mode (`PROCHEIRO_HARNESS_MODE=1`).
  `run_fake_compositor.sh` also builds the Blood scripted compositor package
  (`procheiro-compositor`); `run_headless.sh` runs against headless Sway.
- `build.sh` / `verify.sh` – isolated workspace builder and safe check/preview front door, driven by the repository Nix flake (`nix develop`, `nix build`, `nix flake check`, `nix run .#<app>`).

The picker draws a responsive, borderless `FloatingPanel` with exclusive keyboard
on the Overlay layer and Geist type: a transparent 14 pt outer margin frames an
opaque rounded base card with one soft exterior shadow, and search/filter/list/
preview surfaces sit as borderless plates. Layout is a pure function of viewport
size: Side, Stacked, or Collapsed preview chosen from content space, with a 40 pt
filter row, 3×2 grid, or `Filter: <active>` trigger fallback at narrow or short
viewports; the footer drops in fallback and below 340 pt height, and the root
scrolls vertically when needed. Sheets host preview in Collapsed and filters in
fallback. Rows and controls keep at least 40×40 pt targets; rows are single-line
targets with 36 pt visual surfaces inside 40 pt slots (4 pt gaps) inside a 4 pt
inset list plate, with measured truncation; there is no horizontal scroll.
Selection uses a tinted selected surface plus one accent check, focus uses a
neutral focus dot/ink, and pointer presses keep search focused through release or
cancel. `PROCHEIRO_PICKER_SIZE=WxH` sets an optional logical initial size (invalid
values fall back to the 720×480 seed; the missing-env default clamps to the active
output frame minus 32 pt when display metrics exist). Compositor and programmatic
size changes update layout immediately while preserving query, selection, focus,
scroll anchor, and preview intent. `PROCHEIRO_PICKER_MOTION=full|reduced|instant`
(default `full`; invalid falls back to `full`) selects full motion, reduced fades
without movement, or instant snapping. Typed query/result updates, selection,
focus cues, and text/URL preview swaps always land in the input frame. If the
server socket is unavailable, the picker starts `procheiro serve` detached, waits
with bounded readiness polling, and connects; if startup fails, it still opens
with its unavailable status and the bounded startup failure reason.

## Picker environment controls

| Variable | Contract |
| --- | --- |
| `PROCHEIRO_PICKER_SIZE=WxH` | Optional logical initial size in positive integers; invalid input falls back to the 720×480 seed; unset default clamps to output frame minus 32 pt. |
| `PROCHEIRO_PICKER_MOTION=full\|reduced\|instant` | Default `full`; invalid falls back to `full`. Full runs panel entrance, chip fill transitions, image reveal/ghost, row reflow, status, press, hover, and regex motion; selection checks, focus dots, text/URL previews snap. Reduced keeps 120–180 ms fades and the 150/300 ms loading timers only; instant snaps all state changes. |
| `PROCHEIRO_PICKER_TRACE=1` | Prints the startup line with layer shell, theme origin, contrast, font set, motion mode, rendered-pair validation, and logical/physical size, plus the close counters line. No clipboard payloads are logged. |

There is no config file. Theme loading reads Omarchy `colors.toml` and `shell.toml`
tokens, derives OKLCH roles, validates rendered pairs, repairs lightness, and falls
back to the built-in dark/light palette; border and selected menu tokens are ignored.
Geist Sans uses Blood user font slots 16/17/18 for weights 0/1/2 and Geist Mono uses
slot 19 weight 0; if any bind fails, all UI and mono roles fall back together to the
built-in faces. No font files are bundled.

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
cycles smart/sensitive/insensitive case mode. Active non-default mode labels and regex
errors render once at the trailing edge; `F1` opens the on-demand Shortcuts sheet.
Rows show one measured-truncated line with one trailing pin star and no kind badge or
detail line. Empty, no-match, daemon, and regex-error states render short copy once in
the list pane; Clear search resets query/filter/modes and refocuses search. The footer
status is at most two words and appears only after a state change.

## Preview behavior

- `Ctrl+/` toggles the preview pane in Side/Stacked layouts. In Collapsed layouts it
  opens a preview body sheet while keeping preview intent; resizing back to Side or
  Stacked restores the pane. `Esc` closes an open sheet first.
- Preview has no header and keeps one reserved 16 pt bottom metadata line joining only
  present facts (source app, image dimensions, human-readable size) with a middle dot;
  it never prints `unknown`, MIME type, use count, or pin state. Text and URL previews
  wrap in scrolling Geist Mono near 65 characters and break long unbroken tokens; URLs
  show once with no offline note. Text previews cap at 8192 bytes and URLs at 1024 bytes.
- Image previews reserve `min(preview_inner_w, 640) × min(preview_content_h, 480)`,
  aspect-fit without upscaling, and use centered `Loading image…` / `Image preview unavailable`
  states in the reserved media box. Text and URL preview swaps snap on the input frame;
  image reveals fade/scale on the animated channel. Image decode/resampling runs on the
  background worker task, not in drawing,
  key handling, or image upload; resize work coalesces to the latest reserved box, stale
  outcomes are rejected, the prior upload stays visible until the replacement lands,
  and uploads happen on the main loop once an outcome is accepted.
- Hiding an image preview releases the uploaded image and drops the upload state back
  to `ImageNeedDecode`; showing it again queues a fresh decode job instead of reusing
  the released upload. In-flight or stale decode outcomes are ignored by job and
  entry id. Offline previews fetch no network metadata or favicons.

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
./procheiro/verify.sh preview --size 320x280 -o bin/picker-preview-320.png
./procheiro/verify.sh headless
```

Or from outside the shell:

```sh
nix build
nix flake check
```

`build.sh` assembles the isolated temporary workspace from the repo's
`procheiro-core`/`procheiro-wayland`/`procheiro-compositor`/`procheiro` plus
the pinned Blood source packages at
`BLOOD_SRC` (`pkg/abi`, `pkg/color`, `pkg/gpu`, `pkg/motion`, `pkg/ui`,
`pkg/toml`, optional `pkg/verify`), compiles with `BLOOD_CC`, and links the
UI/wgpu-native stack and Blood FFI Wayland client. `--check` runs package
checks only, `--verify` adds a build, `--gallery` renders the gallery, and
`--compositor` builds just the scripted compositor package.
Outside Nix, set `BLOOD_SRC` and `BLOOD_CC` explicitly; no per-user wrapper
paths are assumed.

Root workspace commands (`blood check`, `blood test`, `blood lint`) cover
`procheiro-core`, `procheiro-wayland`, and `procheiro-compositor`;
`verify.sh check` runs those and the package checks. The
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
session or modifying the live clipboard, daemon, configuration, or user state.
Visual inspection stays windowless.

```sh
# 25-capture manifest gallery rendered offscreen -> bin/ui-gallery/*.png
./procheiro/harness/render_ui_gallery.sh

# Real picker with fake fixtures in isolated headless Sway -> bin/picker-preview.png
./procheiro/harness/headless_picker_preview.sh -o bin/picker-preview.png --type git

# Sized headless preview: output and capture crop follow the requested logical size
./procheiro/harness/headless_picker_preview.sh --size 320x280 -o bin/picker-preview-320.png
./procheiro/verify.sh preview --width 1024 --height 768 --key F1 -o bin/picker-preview-1024.png
```

`procheiro/picker/gallery_manifest.tsv` is the single source for 25 capture names,
logical sizes, scales, and fixtures: 17 baseline 720×480 Scale1× states (including
the Shortcuts overlay) plus 8 responsive captures (320×280 grid text and preview
sheet, 360×600 stacked text, 480×320 collapsed short, 1024×768 side text/image,
300×260 trigger fallback, and 720×480 Scale2× text). `render_ui_gallery.sh` delegates
to `build.sh --gallery` (or `verify.sh gallery`), which clears old PNGs, runs the
opt-in `picker/gallery_tests.blood` test in the isolated workspace, opens a headless
window per manifest capture at its requested logical size and scale with
`.prefer(.Instant)`, renders through `.Headless`, `present_offscreen`, and
`Window.screenshot`, asserts layout facts, node bounds, focus, selection, scroll
preservation, zero borders, copy inventory rows, and PNG pixel sizes, then verifies
the manifest count and each capture's physical pixel dimensions and lists them. No
pixel goldens are used. `headless_picker_preview.sh` uses an isolated headless Sway
compositor (`WLR_BACKENDS=headless`, `WLR_RENDERER=pixman` by default, pinned scale
1, `WLR_HEADLESS_OUTPUTS=1`), the fake daemon over a private runtime socket, and
`grim`; it waits for the picker's initial search request and checks the startup trace
for theme, contrast, font set, motion mode, and requested logical/physical size.
`--size WxH` or `--width W --height H` sets the headless output and capture crop;
invalid or mismatched sizes fail usage. Both need the dev shell toolchain
(`nix develop`) or `PROCHEIRO_BIN` for previews; neither opens a window on the live
session.
