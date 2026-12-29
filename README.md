# Procheiro

Procheiro is a standalone clipboard history manager for Hyprland on Wayland: a
single `procheiro` binary provides the clipboard server, the keyboard-first
responsive layer-shell picker, and the CLI over an owner-only Unix socket. The
server captures recent text, links, file lists, and images and stores them
locally.

It does not manage, replace, or import from other clipboard managers, and it
does not modify host session or configuration files. It makes no network calls
at runtime.

## Components

| Binary | Blood entry | Roles |
| --- | --- | --- |
| `procheiro` | `procheiro.main` | Single binary with three modes. With no arguments it opens the responsive layer-shell picker (720×480 default seed) with viewport-driven Side/Stacked/Collapsed layout, filter row/3×2 grid/trigger fallback, 40 pt single-line rows, search, offline preview, Shortcuts sheet, full/reduced/instant motion, pin/delete, and copy-on-Enter. `procheiro serve` runs the foreground server, which owns one Wayland data-control connection, captures and restores clipboard selections, stores history in `$XDG_STATE_HOME/procheiro`, enforces content/privacy policy and bounds, and serves the Unix-socket API. Other `procheiro <subcommand>` invocations run the CLI for status, search, list, copy, pin, delete, pause/resume, clear, and diagnostics (`doctor`). Every client invocation, including `doctor` and the picker, reuses a running server or auto-starts `procheiro serve` detached in the background. |

Paths:

- State: `$XDG_STATE_HOME/procheiro` (default `~/.local/state/procheiro`), with
  `0700` directories and `0600` files. Holds `history.db` (SQLite/WAL),
  content-addressed `blobs/`, and `thumbs/`.
- Runtime: `$XDG_RUNTIME_DIR/procheiro` (`0700`), with `procheiro.sock`
  (`0600`) and `procheiro.lock`. The server removes a stale socket and refuses
  to start a second instance; concurrent first-use clients converge on one
  server through this lock. The optional systemd unit creates the runtime
  directory and removes it on stop.
- No config file is read or written in v1; `procheiro` uses built-in defaults and
  optional picker environment controls (`PROCHEIRO_PICKER_SIZE`,
  `PROCHEIRO_PICKER_MOTION`, `PROCHEIRO_PICKER_TRACE`).

## Prerequisites

### Blood, Clang, and system libraries

- Linux on Wayland with Hyprland. Procheiro uses `ext-data-control-v1` with
  fallback to `wlr-data-control-unstable-v1` v2; both are advertised by
  Hyprland 0.57.2 (tested on Omarchy 4.6.2 / Hyprland 0.57.2). X11, GNOME, KDE,
  macOS, and Windows are out of scope.
- Linux x86-64-v3 or arm64 as supported by Blood. `glibc` 2.27+.
- For clipboard-backed live tests and acceptance: `wl-clipboard` (`wl-copy`,
  `wl-paste`), `wtype`, and `hyprctl` in the active Hyprland session. The picker
  fake-server smoke uses `wtype`, `hyprctl`, and `procheiro-dev` without
  `wl-clipboard`. These tools are used by the `procheiro-dev` live and
  acceptance subcommands, not required by the picker UI itself.

### Nix flake toolchain

The repository owns a Nix flake (`flake.nix` and `flake.lock`) pinned to the
host's nixpkgs 26.11 revision and Blood v0.0.24 source commit
`41b020de0f8213cccfbd1d538d937ca0eb4b9c1a`. It provides:

- `nix develop`: a dev shell with Blood 0.0.24, the pinned Blood source and
  package cache, a generated compiler wrapper with wgpu-native v29 headers and
  libraries plus the UI headers/libraries, `procheiro-dev`, and `sway`, `wtype`,
  `grim`, and `wl-clipboard`. No extra script interpreter is required by the
  package, apps, or dev shell.
- `nix build`: the single `procheiro` binary at `result/bin/procheiro`.
- `nix flake check`: safe headless checks: the root workspace (`procheiro-core`,
  `procheiro-wayland`, `procheiro-compositor`, `procheiro-dev`; 163 tests)
  through `blood check`, `blood test`, and `blood lint`, plus isolated
  `procheiro` and `procheiro-compositor` package checks (256 + 6 tests) via
  `procheiro-dev build --check`, never the live Hyprland or clipboard smokes.
- `nix run .#`: the built `procheiro` binary.

The pinned toolchain uses Clang 21.1.8 (Blood requires Clang 16+; `pkg/ui`
requires Clang 19+), `wgpu-native` 29.0.1.1, and NixOS 26.11 nixpkgs. The single
binary links `libwayland-client` directly and the UI stack through wgpu-native,
so every mode (picker, CLI, and `serve`) needs those desktop libraries at
runtime. The checked-in protocol XML files remain protocol data; runtime
interface tables live in `procheiro-wayland`.

For non-Nix environments the developer tool accepts explicit `BLOOD_SRC` (a
Blood v0.0.24 source checkout with `pkg/{ui,abi,color,gpu,motion,toml}`) and
`BLOOD_CC` (a compiler wrapper adding wgpu-native v29 and UI library
include/link flags); no per-user wrapper paths are assumed. Live and acceptance
subcommands that build `procheiro` also need `procheiro-dev` on `PATH` or
`PROCHEIRO_DEV_BIN`; `procheiro-dev live` needs it for `fake-daemon` even with
`PROCHEIRO_BIN`. On such systems, provide the equivalent native
Wayland/XCB/xkbcommon/FreeType/HarfBuzz/Fontconfig headers and libraries.

### Local Blood source and isolated workspace

The root `workspace.blood` contains `procheiro-core`, `procheiro-wayland`,
`procheiro-compositor`, and `procheiro-dev`.
Blood 0.0.24 resolves its UI packages as local workspace members, so
`procheiro-dev build` (used by the flake dev shell, live smoke subcommands,
and acceptance) assembles a temporary workspace from:

- `procheiro-core/`, `procheiro-wayland/`, `procheiro-compositor/`,
  `procheiro/`, `procheiro-dev/`, and `package.lock` from this repo;
- the pinned Blood 0.0.24 source's `pkg/abi`, `pkg/color`, `pkg/gpu`,
  `pkg/motion`, `pkg/ui`, `pkg/toml`, and optional `pkg/verify` (read from
  `BLOOD_SRC`, supplied by `nix develop`).

`procheiro-dev build --compositor` stages only `procheiro-wayland` and
`procheiro-compositor` and does not need `BLOOD_SRC` or the UI packages.
The temporary workspace is created under `${PROCHEIRO_BUILD_TMP:-${TMPDIR:-/tmp}}`
and removed on exit. The root workspace commands (`blood check`, `blood test`,
`blood lint`) cover `procheiro-core`, `procheiro-wayland`,
`procheiro-compositor`, and `procheiro-dev`; use `procheiro-dev build` or
`procheiro-dev check` for the single binary and package checks.

### Hyprland session

- An active Hyprland session with `WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`, and
  `HYPRLAND_INSTANCE_SIGNATURE` exported. Hyprland must advertise
  `ext_data_control_manager_v1` or `zwlr_data_control_manager_v1` and support
  layer-shell (`zwlr_layer_shell_v1`). The server uses the Hyprland request
  socket only for best-effort source app-id (`class`) attribution; it never
  logs or stores window titles.
- The picker requires a working Vulkan driver and the wgpu-native v29 library
  described above.

## Build and checks

Enter the Nix dev shell for the pinned toolchain and headless tools:

```sh
nix develop
```

Inside the shell:

```sh
procheiro-dev                  # default: same as procheiro-dev check
procheiro-dev check            # core + procheiro check/test/lint
procheiro-dev build            # build bin/procheiro
procheiro-dev gallery -o bin/ui-gallery
procheiro-dev preview -o bin/picker-preview.png --type git
procheiro-dev headless         # scripted compositor + headless Sway harnesses
```

Outside the shell, use the flake outputs directly:

```sh
nix build                      # result/bin/procheiro
nix flake check                # safe headless core and package checks
nix run .# -- --version
nix run .#check                # same safe checks
nix run .#build                # writes bin/procheiro
nix run .#gallery              # writes bin/ui-gallery/*.png
nix run .#preview -- -o bin/picker-preview.png --type git
```

`blood check`, `blood test`, and `blood lint` at the repository root cover
`procheiro-core`, `procheiro-wayland`, `procheiro-compositor`, and
`procheiro-dev`; `procheiro-dev check` also runs the isolated `procheiro`
package checks, without opening a window or touching the clipboard.
`procheiro-dev build` remains the isolated-workspace builder used by the flake
and scripts: `--check` runs package checks only, `--verify` adds a build,
`--gallery` renders the gallery, and `--compositor` builds the scripted
compositor package. `procheiro-dev build` writes `bin/procheiro` by default
(`-o OUT` overrides the path) and links both the UI/wgpu-native stack and the
Blood FFI Wayland data-control client.

`procheiro-dev` subcommands are `check`, `build`, `gallery`, `headless`,
`preview`, `live`, `live-daemon-smoke`, `live-picker-daemon-smoke`,
`live-hyprland-smoke`, `acceptance`, and `fake-daemon`. `live`,
`live-picker-daemon-smoke`, and `acceptance` open a visible picker layer on
Hyprland and take keyboard focus; `acceptance` and `live-picker-daemon-smoke`
use the real clipboard and clear the test payload on exit. `live-daemon-smoke`
opens no layer but uses and clears the real clipboard;
`live-hyprland-smoke` only reads the host selection for comparison. `procheiro-dev`
removes its temporary workspaces on exit or signal. A fresh copy of this
repository builds with the same flake and tool commands.

## Install

Install the single binary into `~/.local/bin` (the systemd unit's `ExecStart`
expects `~/.local/bin/procheiro`):

```sh
install -Dm755 bin/procheiro ~/.local/bin/procheiro
```

Make sure `~/.local/bin` is on your `PATH` for `procheiro` (or invoke it by full
path).

## Systemd user unit (optional)

The systemd user unit is optional: any client command or picker launch
auto-starts the background server on first use. Enabling the unit starts
`procheiro serve` at graphical login so clipboard capture begins before the
first client invocation. The unit lives at
`packaging/systemd/procheiro.service`:

```ini
[Unit]
Description=Procheiro clipboard history server
PartOf=graphical-session.target
After=graphical-session.target
ConditionEnvironment=WAYLAND_DISPLAY

[Service]
Type=simple
ExecStart=%h/.local/bin/procheiro serve
Restart=on-failure
RestartSec=1
RuntimeDirectory=procheiro
RuntimeDirectoryMode=0700
UMask=0077

[Install]
WantedBy=graphical-session.target
```

It is `Type=simple`, not socket-activated (the server must already be running
to capture copies before the first hotkey), stops with
`graphical-session.target`, and only starts when `WAYLAND_DISPLAY` is present
in the user manager environment. Hyprland/UWSM import `WAYLAND_DISPLAY` into the
user manager; check with `systemctl --user show-environment | grep WAYLAND_DISPLAY`.

### Install and enable

```sh
install -Dm644 packaging/systemd/procheiro.service \
    ~/.config/systemd/user/procheiro.service
systemctl --user daemon-reload
systemctl --user enable --now procheiro.service
```

`enable --now` starts the server immediately and links it into
`graphical-session.target.wants` so it starts with future graphical sessions.
`ConditionEnvironment=WAYLAND_DISPLAY` skips activation if the unit is started
outside a graphical session (for example over SSH).

### Start, stop, restart, status, logs

```sh
systemctl --user start procheiro.service
systemctl --user stop procheiro.service
systemctl --user restart procheiro.service
systemctl --user status procheiro.service
journalctl --user -u procheiro.service -f
```

Stopping the server sends `SIGTERM`, which closes the Unix socket and removes
the lock file cleanly; systemd removes the `RuntimeDirectory`. The state
directory under `$XDG_STATE_HOME/procheiro` is intentionally preserved across
restarts.

### Disable and uninstall

```sh
systemctl --user disable --now procheiro.service
rm -f ~/.config/systemd/user/procheiro.service
systemctl --user daemon-reload
systemctl --user reset-failed procheiro.service 2>/dev/null || true

# Optional: remove the installed binary.
rm -f ~/.local/bin/procheiro

# Optional: remove history. Deletion is logical, not guaranteed physical erasure.
rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/procheiro"
```

Uninstalling the unit only removes the unit file and stops the service; it
never edits Hyprland, Omarchy, Wayland, or other session configuration. Remove
the state directory only if you want to discard history (see privacy notes
below).

### Verify the unit

```sh
systemd-analyze --user verify ~/.config/systemd/user/procheiro.service
```

`%h/.local/bin/procheiro` must exist for `systemd-analyze verify` to accept
`ExecStart`. To verify a checkout before installing, point `HOME` at a temporary
directory containing `.local/bin/procheiro`:

```sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/proch-unit.XXXXXX")
mkdir -p "$tmp/.local/bin"
cp bin/procheiro "$tmp/.local/bin/procheiro"
HOME="$tmp" systemd-analyze --user verify packaging/systemd/procheiro.service
rm -rf "$tmp"
```

To run the server without systemd (for example from a terminal inside your
Hyprland session):

```sh
procheiro serve
```

The server exits non-zero if `WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`, the state
directory, or a supported data-control protocol is unavailable, and handles
`SIGTERM`/`SIGINT` gracefully.

## Picker usage

Launch `procheiro` with no arguments from your own Hyprland keybinding or
terminal; it connects to the server socket in
`$XDG_RUNTIME_DIR/procheiro/procheiro.sock` and opens a borderless overlay
layer surface (namespace `procheiro`, exclusive keyboard focus): a transparent
14 pt outer margin frames one rounded, opaque base card with a single soft
exterior shadow. The surface uses the 720×480 seed as its default logical size,
clamped to the active output frame minus 32 pt when display metrics exist, or an
explicit `PROCHEIRO_PICKER_SIZE=WxH`. Malformed size values fall back to the
720×480 seed. The layout is viewport-driven and fills any compositor or
programmatic size: Side preview when content space allows a list and preview
side by side, Stacked when it is narrower or shorter, and Collapsed otherwise.
In Collapsed, Ctrl+/ opens preview as a body sheet while keeping preview intent;
resizing back to Side or Stacked restores the pane. Filters use a 40 pt row when
labels fit, a 3×2 grid below that, and a `Filter: <active>` trigger with a
vertical sheet when the viewport is below 320×280 or a row cannot fit. The
footer drops in fallback and below 340 pt height, the root scrolls vertically
when needed, there is no horizontal scroll, and targets stay at least 40×40 pt. If no server is reachable, the picker starts the
same `procheiro` executable detached in `serve` mode, waits with bounded
readiness polling for the Unix socket to answer a Status request, and then
connects; it never prints the CLI startup notice. If startup fails, the picker
still opens with its unavailable status and bounded failure reason rather than
hanging. Procheiro does not install or modify keybindings for you. For example,
in your own Hyprland Lua configuration (this file is not touched by Procheiro):

```lua
hl.bind("SUPER + CTRL + V", hl.dsp.exec_cmd("procheiro"))
```

If another clipboard manager already uses that key or runs its own watcher
(Omarchy ships its own `omarchy.clipboard`), review your own binding and
running programs; Procheiro does not disable, configure, or import from other
clipboard managers.

### Picker environment controls

| Variable | Contract |
| --- | --- |
| `PROCHEIRO_PICKER_SIZE=WxH` | Optional logical initial size in positive integers. Invalid values fall back to the 720×480 seed. The default when unset clamps to the active output frame minus 32 pt. Compositor configure and programmatic size changes are adopted immediately. |
| `PROCHEIRO_PICKER_MOTION=full\|reduced\|instant` | Motion mode; default `full`. Invalid values fall back to `full`. `reduced` keeps 120–180 ms opacity/color fades and drops position, scale, shake, and stagger; `instant` snaps everything. |
| `PROCHEIRO_PICKER_TRACE=1` | Prints non-payload startup and close diagnostics to stderr. The startup line records layer shell, theme source, contrast and rendered-pair validation, font set, motion mode, and logical and physical size; the close line records keys, edits, action, entries, missing-daemon state, and image state. |

There is no picker config file. The binary does not write theme or host
configuration files.

### Keybindings, filters, and copy

| Input | Action |
| --- | --- |
| Type | Edit the search field (initial focus is set after the first frame) |
| Enter | Copy the selected entry to the clipboard and close when search is focused; on a focused chip, row, filter trigger, or action button, activate that control instead |
| Up / Down / PageUp / PageDown / Home / End | Move the selection |
| Esc | Close an open help/filter/preview sheet, or clear the active query, filter, regex mode, and case mode; if already clear, close |
| Ctrl+R | Toggle fuzzy/regex search mode |
| Ctrl+I | Cycle smart / case-sensitive / case-insensitive matching |
| Ctrl+/ | Toggle preview visibility in Side/Stacked, or the preview sheet in Collapsed |
| Ctrl+P | Pin or unpin the selected entry |
| Delete | Delete the selected entry (logical deletion) |
| F1 | Toggle the on-demand Shortcuts help sheet |
| Click a row | Select that entry without moving keyboard focus off search; hover never takes keyboard selection |
| Filter chips | All, Pinned (`is:pinned`), Text (`type:text`), Links (`type:url`), Images (`type:image`), Files (`type:file`) in a row or 3×2 grid |
| Filter trigger | `Filter: <active>` opens the vertical filter sheet in fallback layout |
| Pointer controls | Clear search, help Close, chips, rows, and buttons use reserved 40×40 pt targets, press feedback, visible focus treatments, and non-color hover/press/focus cues |
| Escape/F1 with a sheet open | Close the topmost sheet or toggle help; background list shortcuts stay inactive until the sheet closes |

- When search is focused, Enter copies the selected entry through the server
  and closes the picker; on a focused chip, row, filter trigger, or action
  button, Enter activates that control instead. The previous window receives no
  automatic paste. Panel close snaps with no exit animation.
- Rows are single-line 40 pt targets with a 36 pt visual surface and 4 pt gaps
  inside a 4 pt inset surface list plate, showing the clipboard preview or
  filename with measured width truncation (`…`; middle truncation for URLs,
  paths, and filenames). Pinned entries get one trailing star with accessible
  label `Pinned`, with no kind badge, detail line, or selection weight change.
  Selection uses the tinted `selected` surface step plus one accent check glyph;
  keyboard focus uses the neutral focus ink plus one focus dot; hover uses a
  small dot only when neither selected nor focused. No vertical selection/focus
  bars are drawn.
- Pointer presses on rows, chips, the filter trigger, and action buttons keep
  the search field focused from pointer-down through release or cancel, so
  typing and caret state stay ready and the search bar does not blink.
- Filters narrow the local list and inject only the settled search token into
  the outgoing query; `Regex`, `Sensitive`, and `Insensitive` labels appear at
  the trailing edge only when active and are fitted to their slot. Empty,
  no-match, daemon, and regex-error states render once with short copy; Clear
  search resets query, filter, and modes and refocuses search. The footer shows
  a status of at most two words only after a state change (`Copy failed` and
  other failures use the danger role) and stays empty when idle.
- Preview has no header. Text and URLs use wrapped, vertically scrolling Geist
  Mono content near 65 characters, breaking long unbroken tokens; URLs show
  once with no offline note. A reserved 16 pt bottom metadata line joins only
  present facts (source app, image dimensions, human-readable size) with a
  middle dot and never prints `unknown`, MIME type, use count, or pin state.
  Text previews cap at 8192 bytes and URLs at 1024 bytes. Image previews reserve
  `min(preview_inner_w, 640) × min(preview_content_h, 480)`, aspect-fit without
  upscaling, and show centered `Loading image…` or `Image preview unavailable`
  states in the reserved media box. Text/URL preview swaps snap on the input
  frame; image previews fade/scale in on the animated channel. Image
  decode/resampling runs off the main loop on a background worker; resize work
  coalesces to the latest reserved box, stale outcomes are rejected, the old
  image stays visible until the replacement decode lands, and uploads happen on
  the main thread. URL previews are offline and fetch no metadata or favicon.
- The Shortcuts sheet opens on demand with `F1` and closes with `Esc` or its
  Close control; it uses two columns at content width 420 pt or more and one
  column below that.
- The picker reads Omarchy theme tokens from
  `$XDG_STATE_HOME/omarchy/current/theme/colors.toml` and `shell.toml`
  (`[menu]` tokens, resolving `hyprland.*` placeholders app-side), composites
  alpha over base, derives opaque roles in OKLCH, validates rendered contrast
  pairs, repairs lightness without changing hue, and falls back to the built-in
  validated dark/light palette when tokens are missing, unreadable, or fail
  contrast. Border and selected menu tokens are ignored. Theme switching is
  instant. It never writes theme or config files.
- Geist Sans is registered in Blood user font slots 16/17/18 for weights 0/1/2
  and Geist Mono in slot 19 weight 0 before first paint. If any family bind
  fails, all UI and mono roles fall back together to the built-in sans/mono
  faces so no screen mixes families; no font files are bundled.
- Set `PROCHEIRO_PICKER_TRACE=1` to print non-payload diagnostics to stderr:
  `picker: layer_shell=... theme=fallback|omarchy contrast_ok=... font_set=geist|builtin motion=full|reduced|instant rendered_pairs=ok|fail logical_w=... logical_h=... physical_w=... physical_h=...`
  on open and
  `picker: keys=... edits=... action=... entries=... missing=... image=...` on
  close.

## CLI and doctor

Run `procheiro` with a subcommand and `--json` or `--human` (default human):

```sh
procheiro status
procheiro search "query words" [--limit N]
procheiro list [--limit N]
procheiro copy ID
procheiro pin ID [--unpin]
procheiro delete ID
procheiro pause
procheiro resume
procheiro clear
procheiro doctor
procheiro serve
```

- With no arguments, `procheiro` opens the picker instead of parsing a command.
- `procheiro serve` runs the clipboard server in the foreground, appears in
  root help (`procheiro --help`), and never spawns another server.
- Every client invocation, including `doctor`, auto-starts the server when the
  socket is missing or unreachable: it reuses a running server, or spawns the
  same `procheiro` executable detached with `serve`, then waits with bounded
  readiness polling over the Unix socket using a Status request. Concurrent
  first-use starts converge through the existing lock.
- In human CLI mode, spawning a background server prints exactly one
  `Starting background server...` line to stderr. `--json` mode prints no
  human notice. The picker prints no startup notice on stderr; if startup fails,
  its UI status carries the bounded reason.
- If startup fails (early exit, missing Wayland access, runtime/state path
  problems, or timeout), the CLI reports a bounded reason and exits with `3`
  (daemon unavailable) without hanging. Protocol or daemon-rejected errors never
  trigger an auto-start. The picker still opens with an unavailable status and
  the bounded reason.
- `copy` restores the selected entry through a fresh Wayland data source;
  history stays intact after the source app exits and only changes ownership on
  explicit restore, clear, or another application copying.
- `clear` removes entries, blobs, thumbnails, caches, and any live selection
  still owned by the server. It is logical removal, not guaranteed physical
  erasure.
- `doctor` checks the socket connection, server version/protocol, state
  directory permissions (`0700`), database schema, Wayland data-control
  availability, and build info, auto-starting the server first on fresh state.
  Each line is `PASS <name>: <detail>` or `FAIL <name>: <detail>`; it ends with
  `doctor: all checks passed` or a failure count.
- Exit codes: `0` success, `1` internal error, `2` usage/query error, `3`
  server unavailable or communication failure, `4` server request rejected,
  `5` doctor reported failed checks.
- Output never includes clipboard payloads, previews, credentials, or window
  titles. `--json` errors are written to stderr as `{"code":"...","message":"..."}`.

## Privacy and storage defaults

- **Password-manager hints skipped:** offers containing
  `x-kde-passwordManagerHint` are never persisted; capture fails closed.
- **Pause/incognito:** `procheiro pause` stops capture until
  `procheiro resume` (the server still serves status and history).
- **Primary selection ignored** by default (`capture_primary = false`); only the
  clipboard selection is captured.
- **App-id exclusion is defense in depth only:** source app id is
  best-effort from the focused Hyprland window `class` (never its title), and
  the default excluded app-id list is empty. It is not a substitute for the
  sensitive hint or pause.
- **Bounded local storage:** defaults are 1,000 entries, 2 MiB text, 64 KiB
  URL, 32 MiB image (64 MiB hard ceiling), 32 megapixel decoded cap, 256 px
  thumbnails, and 512 MiB blob quota; LRU eviction never evicts pinned entries;
  TTL is off by default. Content fingerprinting for deduplication is
  non-cryptographic and is not a security or integrity claim.
- **Plaintext at rest, owner-only permissions:** the store is plaintext and
  relies on `0700`/`0600` directory/file permissions and full-disk encryption.
  There is no app-level encryption, and Procheiro makes no Blood crypto
  security, integrity, or encryption claims.
- **Logical deletion, not physical erasure:** `delete`, `clear`, and removing
  the state directory remove rows and files logically. They do not guarantee
  physical erasure on storage devices; use full-disk encryption and consider
  the device's secure-erase facilities if physical erasure matters.
- **No network by default:** the single `procheiro` binary performs no network
  requests at runtime in any mode. URL previews are offline (no title/favicon/
  metadata fetch), there is no cloud sync or telemetry, and only local
  Wayland/Hyprland and Unix sockets are used.
- **No host configuration changes:** the binary does not write Hyprland,
  Omarchy, systemd, or other host configuration. It does not manage other
  clipboard managers. The systemd unit and keybindings are installed manually
  if you choose to use them. Runtime state stays in the XDG state/runtime
  directories; clipboard-backed live tests use temporary `HOME`/XDG
  directories and snapshot host config before and after; the picker
  fake-server smoke uses temporary runtime/log files and never touches the
  clipboard or host configuration.

## Acceptance and verification

See [`docs/verification.md`](docs/verification.md) for the exact fresh-build,
acceptance, and systemd unit verification commands and observed results.

Clipboard-backed live checks (`procheiro-dev acceptance`,
`procheiro-dev live-daemon-smoke`, and
`procheiro-dev live-picker-daemon-smoke`) require an active Hyprland session
(`WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`, reachable `hyprctl version`) and
`wl-clipboard` (`wl-copy`, `wl-paste`); picker-driven checks also need `wtype`.
They use the real clipboard during the test and clear the test payload on exit;
do not run them if clearing the current clipboard is unacceptable. They use
temporary state/runtime/config/home/cache directories and verify host
configuration is unchanged.

The picker fake-server smoke (`procheiro-dev live`) requires
`WAYLAND_DISPLAY`, `hyprctl`, `wtype`, and `procheiro-dev` (or
`PROCHEIRO_DEV_BIN`), and never reads or writes the real clipboard. Building
`procheiro` additionally requires `blood`, `BLOOD_SRC`, and `BLOOD_CC`
(provided by `nix develop`) unless a prebuilt `PROCHEIRO_BIN` is supplied.
The shared Blood JSON assertion and JSON-log polling helpers in
`procheiro-dev/json_checks.blood` validate the preview and live fake-daemon
logs and CLI responses and are covered by tests.

### End-to-end acceptance

Inside the dev shell:

```sh
procheiro-dev acceptance
```

`procheiro-dev acceptance` builds via `procheiro-dev build` unless `PROCHEIRO_BIN`
is supplied; inside `nix develop`, `BLOOD_SRC` and `BLOOD_CC` are provided.
Without `PROCHEIRO_BIN`, the equivalent exports can be set explicitly on a
non-Nix host.

The acceptance subcommand:

1. Builds the single `procheiro` binary in the established isolated workspace
   via `procheiro-dev build`. It exits non-zero (2) if `blood`, `BLOOD_CC`,
   `BLOOD_SRC` packages, `procheiro-dev` (or `PROCHEIRO_DEV_BIN`), Hyprland
   tools, or `WAYLAND_DISPLAY` prerequisites are missing. A prebuilt single
   binary can be supplied with `PROCHEIRO_BIN`; when set, it must be executable
   and is preflighted before temporary state is created, while
   `BLOOD_SRC`/`BLOOD_CC`/`procheiro-dev` are not needed.
2. Starts from fresh owner-only temporary runtime/state/config/home directories
   with no pre-started server and runs `procheiro doctor` first use; verifies it
   auto-starts the server, prints exactly one `Starting background server...`
   line on stderr, and reports all checks passing. Then checks runtime dir
   `0700`, state dir `0700`, socket `0600`, and database `0600`, asserts the
   auto-started server holds no INET (TCP/UDP/raw) sockets, and verifies JSON
   reuse stays silent.
3. Requires the doctor report to include the socket, server version, state
   permissions, database, Wayland checks, and `doctor: all checks passed`.
4. Copies a unique target text entry and a decoy entry through the real
   clipboard, verifies both are captured and searchable through the CLI.
5. Opens the picker layer by launching `procheiro` with no arguments on
   Hyprland, verifies the `procheiro` namespace and startup trace fields
   (`layer_shell=true`, `theme=fallback|omarchy`, `contrast_ok=true`,
   `rendered_pairs=ok`, `font_set=geist|builtin`, the resolved
   `motion=full|reduced|instant`, and logical and physical width/height), asserts the picker holds no INET sockets, types the
   unique target with `wtype`, presses Enter, verifies the picker trace reports
   focused search and `action=copied`, the layer and process exit cleanly, and
   the clipboard contains the target rather than the decoy.
6. Verifies history is intact after copy, runs `clear` and confirms entries,
   bytes, and server-owned live selection are gone, stops the auto-started
   server gracefully with socket/lock removed, and asserts host configuration is
   unchanged.

On success it prints one line starting with `acceptance ok:`.

### Live smoke subcommands

`procheiro-dev live`, `live-picker-daemon-smoke`, and `acceptance` intentionally
open the picker layer on the live Hyprland output and take keyboard focus;
`live-daemon-smoke` opens no layer but uses and clears the real clipboard;
`live-hyprland-smoke` is read-only host selection capture and writes nothing.
Use the windowless previews below for visual inspection.

```sh
procheiro-dev live-daemon-smoke
procheiro-dev live-picker-daemon-smoke
procheiro-dev live
procheiro-dev live-hyprland-smoke
```

- `procheiro-dev live-daemon-smoke` requires `hyprctl`, `wl-copy`, `wl-paste`,
  `WAYLAND_DISPLAY`, and `XDG_RUNTIME_DIR`; it opens no picker layer or window
  but uses the real clipboard and clears the test payload on exit. It builds
  `procheiro` unless `PROCHEIRO_BIN` is supplied (the build needs `blood`,
  `BLOOD_SRC`, `BLOOD_CC`, and `procheiro-dev` on `PATH` or
  `PROCHEIRO_DEV_BIN`). With no pre-started server it exercises first-use human
  auto-start and its one-line notice, JSON reuse silence, doctor reuse, a second
  foreground `serve` rejected by the lock without spawning or replacing the
  server, concurrent fresh JSON starts converging on one server, bounded
  startup-failure exit `3` with reason (human and JSON), and live capture, CLI
  search/list/copy/restore, clear, sensitive hint skip, graceful auto-started
  server shutdown, and host config unchanged.
- `procheiro-dev live-picker-daemon-smoke` requires `hyprctl`, `wtype`,
  `wl-copy`, `wl-paste`, and `procheiro` build prerequisites (`blood`,
  `BLOOD_SRC`, `BLOOD_CC`, and `procheiro-dev` or `PROCHEIRO_DEV_BIN`) unless
  `PROCHEIRO_BIN` is supplied. It opens the picker layer and takes keyboard
  focus, launching the picker as `procheiro` with no arguments and no
  pre-started server: verifies the picker auto-starts the server without a CLI
  notice and the server persists after the picker closes, then covers real
  server + picker image preview, search+copy, pin, delete, layer cleanup, a
  startup failure that still opens the picker with a bounded unavailable
  reason, graceful server shutdown, and host config unchanged.
- `procheiro-dev live` never touches the real clipboard and never writes host
  configuration. It opens the picker layer and takes keyboard focus. It
  requires `WAYLAND_DISPLAY`, `hyprctl`, `wtype`, and `procheiro-dev` (or
  `PROCHEIRO_DEV_BIN`) for `fake-daemon`, plus `blood`/`BLOOD_SRC`/`BLOOD_CC`
  unless `PROCHEIRO_BIN` is supplied; a supplied `PROCHEIRO_BIN` must be
  executable and is preflighted before temporary state is created. It copies
  host Omarchy theme tokens into the private state tree when present and expects
  `theme=omarchy` only when host token files were copied, otherwise
  `theme=fallback`; the trace failure message names the expected theme. It then
  launches `procheiro` with no arguments against a fake server over a temporary
  Unix socket: typed query, Changed-event refresh, copy, image preview upload,
  and layer cleanup.
- `procheiro-dev live-hyprland-smoke` opens no layer or window and is a
  read-only capture: it reads the current host selection without writing it,
  compares captured bytes and offer types, and skips cleanly when the host
  clipboard has no supported readable selection.
- `procheiro-dev check` (also the default when no subcommand is given) runs
  safe headless checks only and needs `blood`, `BLOOD_SRC`, and `BLOOD_CC`
  (provided by `nix develop`); there is no prebuilt-binary override for
  `check`. `procheiro-dev preview` accepts `PROCHEIRO_BIN`, and
  `procheiro-dev headless` accepts `HARNESS_BIN` or `PROCHEIRO_BIN`, to skip
  the binary build with a prebuilt `procheiro`.

Temporary directories default to `${TMPDIR:-/tmp}`. The dev shell sets
`TMPDIR=/tmp` so test-created Unix socket paths stay under the 108-byte
`sun_path` limit. `PROCHEIRO_LIVE_TMP` controls run directories for
`procheiro-dev preview`, `procheiro-dev headless`, all live smoke subcommands,
and `procheiro-dev acceptance`, while `PROCHEIRO_BUILD_TMP` controls build
workspaces in `procheiro-dev check`, `procheiro-dev build`,
`procheiro-dev gallery`, `procheiro-dev headless`, `procheiro-dev preview`, the
live smoke subcommands, and `procheiro-dev acceptance`.

### Windowless UI previews

These commands render picker PNGs without appearing on the live Hyprland
session or modifying the live clipboard, daemon, or user state. Visual
inspection stays windowless; never open the picker on the live session for
visual review.

```sh
# 25-capture manifest gallery -> bin/ui-gallery/*.png (default preview)
procheiro-dev gallery -o bin/ui-gallery

# Real picker + fake daemon in isolated headless Sway -> bin/picker-preview.png
procheiro-dev preview -o bin/picker-preview.png --type git

# Sized headless previews: output and capture crop follow the requested logical size
procheiro-dev preview --size 320x280 -o bin/picker-preview-320.png
procheiro-dev preview --width 1024 --height 768 --key F1 -o bin/picker-preview-1024.png
```

`procheiro/picker/gallery_manifest.tsv` is the single source for gallery
capture names, logical sizes, scales, and fixtures. It defines 25 captures: 17
baseline 720×480 Scale1× states (the 16 existing categories updated for the
shipped copy plus the Shortcuts overlay) and 8 responsive captures (320×280
populated text with the 3×2 filter grid, 320×280 preview sheet, 360×600 stacked
text, 480×320 collapsed short layout, 1024×768 side text, 1024×768 image,
300×260 trigger fallback, and 720×480 Scale2× text). The opt-in
`picker/gallery_tests.blood` test and `procheiro-dev gallery` read the same
manifest; `procheiro-dev gallery` checks the manifest capture count and verifies
each PNG exists at the requested logical size times scale (Scale2× is physical
1440×960 for 720×480). The test opens a headless window per capture at the
requested logical size and scale with `.prefer(.Instant)`, renders through
`present_offscreen` and `Window.screenshot` with no Wayland/X11 surface or
visible window, and asserts layout facts, node bounds, focus, selection, scroll
preservation across resize, zero borders, copy inventory rows, and screenshot
pixel dimensions. It uses no pixel goldens. `procheiro-dev gallery` assembles
the isolated workspace, clears old PNGs in the output directory, enables the
gallery test with `PROCHEIRO_GALLERY_OUT`, and runs
`blood test procheiro -k gallery --show-output` with cached verdicts disabled
directly in that final output directory for UTF-8 paths. Both `-o DIR` and
`PROCHEIRO_GALLERY_OUT` are read as lossless `OsPath` bytes; for non-UTF-8
output paths (the child environment requires strings), it stages captures in a
private UTF-8 temporary directory, copies the PNGs into the raw-byte output
directory preserving modes, verifies the manifest count and pixel dimensions
through the single `procheiro-core` gallery verifier, and prints the final
display-safe paths. Normal `blood test procheiro` runs return immediately when
`PROCHEIRO_GALLERY_OUT` is unset.

`procheiro-dev preview` starts a private 0700 runtime/state/config/home/cache
tree, runs Sway with `WLR_BACKENDS=headless`, `WLR_RENDERER=pixman` (override
with `WLR_RENDERER`), `WLR_HEADLESS_OUTPUTS=1`, pinned scale 1, and
`WLR_LIBINPUT_NO_DEVICES=1`, serves the fake daemon fixtures over the private
socket, launches the real picker, and waits for its initial search request and
startup trace (checking theme, contrast, font set, motion mode, and requested
logical and physical size). It accepts a requested size with `--size WxH` or
`--width W --height H` in positive integers; invalid or mismatched size options
fail usage with exit 2. A requested size sets the headless output and `grim`
capture crop to that logical size; without a size option the default 720×480
picker is centered in the default 1024×768 output. It optionally types text
(`--type TEXT`) and waits for the resulting search request, or sends one key
(`--key KEY`) with `wtype`, then captures with `grim`. It requires `sway`,
`grim`, `wtype`, and either `PROCHEIRO_BIN` or `procheiro-dev`/the build toolchain
from `nix develop`; available Omarchy theme token files (`colors.toml`,
`shell.toml`) are copied read-only into the private state directory so previews
keep the current palette. The output defaults to `bin/picker-preview.png` and
can be overridden with `-o OUT`. Temporary work directories are removed on
exit.

### Verification commands and troubleshooting

```sh
# Toolchain and build inputs (inside `nix develop`)
nix develop
blood --version
test -x "$BLOOD_CC" && test -d "$BLOOD_SRC/pkg/ui" && echo "toolchain ok"

# Safe checks (core + package), gallery, preview, harnesses
procheiro-dev check
procheiro-dev gallery -o bin/ui-gallery
procheiro-dev preview -o bin/picker-preview.png --type git
procheiro-dev preview --size 320x280 -o bin/picker-preview-320.png
procheiro-dev headless

# Or from outside the shell
nix flake check
nix build

# Opt-in live checks (visible layer/focus; acceptance uses the real clipboard)
procheiro-dev live
procheiro-dev acceptance

# Unit syntax and live server diagnostics (optional unit; clients auto-start the server)
systemd-analyze --user verify ~/.config/systemd/user/procheiro.service
procheiro status --json
procheiro doctor
PROCHEIRO_PICKER_SIZE=1024x768 PROCHEIRO_PICKER_MOTION=reduced PROCHEIRO_PICKER_TRACE=1 procheiro

# Inspect runtime/socket permissions and picker layer
stat -c '%a %n' "$XDG_RUNTIME_DIR/procheiro" "$XDG_RUNTIME_DIR/procheiro/procheiro.sock"
hyprctl layers -j | grep procheiro
```

Common failures:

- **`missing blood on PATH` / `missing BLOOD_CC` / `missing BLOOD_SRC`**: run inside the dev shell (`nix develop`), or on a non-Nix host set `BLOOD_SRC` to a Blood v0.0.24 source checkout and `BLOOD_CC` to a compiler wrapper with the wgpu-native v29 and UI include/link flags.
- **`BLOOD_SRC=... has no pkg/color|gpu|motion` or workspace dependency errors**: point `BLOOD_SRC` at a Blood v0.0.24 source checkout matching the compiler; the dev shell pins the exact source commit and copies those UI dependency packages into the isolated workspace.
- **`procheiro: failed to open layer surface`**: no Hyprland/Wayland layer-shell session (or `WAYLAND_DISPLAY` is wrong). Check `hyprctl version` and `WAYLAND_DISPLAY`.
- **Picker shows a missing-renderer error or gallery fails to open a headless window**: build through the flake dev shell (`nix develop` / `nix build`) so wgpu-native v29 and the Vulkan loader wrapper are linked, and confirm a Vulkan driver is available (RADV or Mesa llvmpipe on NixOS).
- **CLI package tests fail with `std.sys.IoError` in `blood test procheiro`**: `TMPDIR` is too long for the test Unix socket paths; use the dev shell or set a short temp root such as `TMPDIR=/tmp`.
- **`daemon: Wayland connection failed`**: start inside Hyprland with `WAYLAND_DISPLAY` pointing at the live compositor; verify the compositor advertises data-control (`hyprctl version`, `ext-data-control-v1`/`wlr-data-control`).
- **Systemd unit skipped / inactive with condition failure**: `WAYLAND_DISPLAY` is not in the user manager environment; check `systemctl --user show-environment | grep WAYLAND_DISPLAY`, run inside the graphical session, or import the environment in your session setup. `PartOf=graphical-session.target` stops it on session exit.
- **`daemon: another daemon is already running`**: a foreground `procheiro serve`
  found a live server holding the lock; clients reuse that server and a racing
  first-use auto-start converges through the same lock. Stop the existing
  process/unit (`systemctl --user stop procheiro.service` or kill the running
  `procheiro serve` process) if you intend to run the foreground server; check
  `$XDG_RUNTIME_DIR/procheiro/procheiro.lock`. A stale socket from a crashed
  process is removed automatically, an active lock is not.
- **`state directory permissions are 0644, expected 0700`** in doctor: fix `chmod 700 "${XDG_STATE_HOME:-$HOME/.local/state}/procheiro"` and its subdirectories, then rerun `procheiro doctor`.
- **Copied text is not captured**: check `procheiro status` (paused?), `doctor`, sensitive marker (`x-kde-passwordManagerHint` is intentionally skipped), primary selection (ignored by default), or an existing clipboard manager competing for selection ownership.
- **`socket unreachable` / `background server failed to start`**: check the
  reported bounded reason (for example missing Wayland access, runtime directory
  permissions, or a blocked state path); run inside Hyprland with
  `XDG_RUNTIME_DIR` writable (`0700`), or enable `procheiro.service` so the
  server starts at login. Check `$XDG_RUNTIME_DIR/procheiro/procheiro.sock`
  mode (`0600`) and `journalctl --user -u procheiro.service`. Human CLI mode
  prints `Starting background server...` on stderr when it spawns; `--json`
  mode stays silent.
- **`procheiro-dev acceptance` fails prerequisites**: it exits 2 with the missing tool/path; enter `nix develop` (provides `wtype`, `sway`, and build inputs), run inside Hyprland, or pass `PROCHEIRO_BIN` with `wl-clipboard` installed.
