# Procheiro picker

Layer-shell clipboard history picker (`procheiro_picker.main`) built with Blood and
`pkg/ui`. It draws a static 720×480 `FloatingPanel` with exclusive keyboard on the
Overlay layer, no open/close or list motion, a search field, typed filter chips, a
virtualized history list, an offline preview pane, and a status footer.

## Structure

- `state.blood` – picker state types, preview state machine (`PreviewStage`), pure
  key/message handling (`on_picker`), and pending search/action/selection policies.
- `draw.blood` – static `pkg/ui` view tree (`draw_picker`) split into search, filters,
  list, preview, and footer helpers.
- `theme.blood` – Omarchy `colors.toml`/`shell.toml` token loading through `pkg/toml`,
  `hyprland.*` placeholder resolution, WCAG contrast validation, and centralized
  built-in dark/light fallbacks (`Palette.background` / `selected_background`).
- `preview.blood` – base64 PNG decoding and aspect-fit resampling helpers.
- `preview_worker.blood` – background decode worker over `std.sync.Channel`s. The
  main loop uses nonblocking `try_send`/`try_recv`; decoded RGBA uploads to
  `pkg/ui` only on the main thread when a result is accepted. Stale job/entry results
  are ignored and old image uploads are released.
- `client.blood` – persistent shared-transport Unix socket client that matches
  request ids and drains `Changed` events.
- `main.blood` – event loop, response handling, action dispatch, preview upload, and
  trace output (`PROCHEIRO_PICKER_TRACE=1`).

## Search and filters

The picker reuses `procheiro_core.SearchCaseMode` and
`procheiro_core.SearchPatternMode` (`Fuzzy` default, `Regex` explicit) and sends
`Command.Search { query, limit, pattern_mode, case_mode }` over the shared protocol.
The filter chips narrow the local list immediately and inject only the settled
PROCH-17 grammar token into the outgoing search query:

| Chip | Token | Local match | Daemon token |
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
`procheiro-core`/`procheiro-picker` plus a local Blood checkout's `pkg/ui` and
dependencies (including `pkg/toml`), compiles with the `BLOOD_CC` wrapper
(`$HOME/.local/bin/wgpu-cc`), and writes the requested output binary:

```sh
BLOOD_SRC=/home/ulezot/Projects/other/blood \
BLOOD_CC="$HOME/.local/bin/wgpu-cc" \
./procheiro-picker/build.sh -o bin/procheiro-picker
```

`verify.sh` uses `build.sh --verify` to also run check, tests, and lint before
running the live smoke:

```sh
BLOOD_SRC=/home/ulezot/Projects/other/blood \
BLOOD_CC="$HOME/.local/bin/wgpu-cc" \
./procheiro-picker/verify.sh
```

Root workspace commands (`blood check`, `blood test`, `blood lint`, and the
core/daemon/client builds) cover only the non-picker members because of this
compiler limitation. See the repository root `README.md` for full build,
packaging, systemd unit, acceptance, and operating documentation.

`live_smoke.sh` can also be run directly. It uses the same `BLOOD_SRC` default
(`/home/ulezot/Projects/other/blood`; override `BLOOD_SRC` and `BLOOD_CC` for
another checkout) or `PICKER_BIN` for a prebuilt binary, a fake daemon over a
temporary Unix socket, and a temporary `XDG_RUNTIME_DIR` (`PROCHEIRO_LIVE_TMP`
and `PROCHEIRO_BUILD_TMP` override temporary paths). It verifies the Overlay
layer appears, types `git`
with `wtype`, verifies search and `Changed`-event refresh, presses Enter to copy id 1,
runs a second picker to select the image entry and verify background decode/upload
(`picker: image ready`), and checks each picker exits and removes its layer. The
fake daemon speaks the shared newline-JSON protocol and parses the same typed filter
tokens; it never touches the host clipboard or writes host configuration. Live
smoke prerequisites are an active Hyprland/Wayland session with `hyprctl`, `wtype`,
and `python3`.
