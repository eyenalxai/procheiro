# Procheiro

Procheiro is a standalone clipboard history manager for Hyprland on Wayland: a
single-owner daemon captures recent text, links, file lists, and images, stores
them locally, and serves a keyboard-first 720×480 layer-shell picker and a CLI
over an owner-only Unix socket.

It does not manage, replace, or import from other clipboard managers, and it
does not modify host session or configuration files. It makes no network calls
at runtime.

## Components

| Binary | Blood entry | Role |
| --- | --- | --- |
| `procheiro-daemon` | `procheiro_daemon.main` | Owns one Wayland data-control connection, captures and restores clipboard selections, stores history in `$XDG_STATE_HOME/procheiro`, enforces content/privacy policy and bounds, and serves the Unix-socket API. |
| `procheiro-client` | `procheiro_client.main` | CLI for status, search, list, copy, pin, delete, pause/resume, clear, and diagnostics (`doctor`). |
| `procheiro-picker` | `procheiro_picker.main` | Layer-shell overlay picker (720×480) with search, filters, virtualized results, offline preview, pin/delete, and copy-on-Enter. |

Paths:

- State: `$XDG_STATE_HOME/procheiro` (default `~/.local/state/procheiro`), with
  `0700` directories and `0600` files. Holds `history.db` (SQLite/WAL),
  content-addressed `blobs/`, and `thumbs/`.
- Runtime: `$XDG_RUNTIME_DIR/procheiro` (`0700`), with `procheiro.sock`
  (`0600`) and `procheiro.lock`. The daemon removes a stale socket and refuses
  to start a second instance. The systemd unit creates the runtime directory
  and removes it on stop.
- No config file is read or written in v1; the binaries use built-in defaults.

## Prerequisites

### Blood, Clang, and system libraries

- Linux on Wayland with Hyprland. Procheiro uses `ext-data-control-v1` with
  fallback to `wlr-data-control-unstable-v1` v2; both are advertised by
  Hyprland 0.57.2 (tested on Omarchy 4.6.2 / Hyprland 0.57.2). X11, GNOME, KDE,
  macOS, and Windows are out of scope.
- **Blood v0.0.19** on `PATH` (`blood --version` prints `blood 0.0.19 ...`). The
  lockfile pins the Blood packages (`sql`, `sql.sqlite`, `bsqlite`, `fuzzy`,
  `regex`, `image`).
- **Clang**: Blood requires Clang 16+; the picker's `pkg/ui` requires Clang 19+
  (verified here with Clang 23.1.5). `pkg/ui` also needs development headers and
  libraries for Wayland client, XCB/XCB-RandR, xkbcommon, FreeType, HarfBuzz,
  and Fontconfig. For example on Arch/Omarchy: `wayland` (libwayland-client
  headers and `wayland-scanner`), `libxkbcommon`, `libxcb`, `freetype2`,
  `harfbuzz`, `fontconfig`, and `clang`. The daemon links
  `libwayland-client` and uses the checked-in generated data-control protocol
  sources; regenerate them only if protocols change (see
  `procheiro-daemon/harness/regen_wayland_bindings.sh`, requiring
  `wayland-scanner`).
- Linux x86-64-v3 or arm64 as supported by Blood. `glibc` 2.27+.
- For clipboard-backed live tests and acceptance: `wl-clipboard` (`wl-copy`,
  `wl-paste`), `wtype`, `hyprctl` in the active Hyprland session, and `python3`.
  The picker fake-daemon smoke uses `wtype`, `hyprctl`, and `python3` without
  `wl-clipboard`. These tools are used by the harnesses/acceptance, not required
  by the picker UI itself.

### wgpu-native v29 for the picker

The picker renders through `pkg/ui`'s wgpu-native v29 Vulkan backend. Install
wgpu-native v29 under `~/.local/wgpu-native` with the headers at
`~/.local/wgpu-native/include/webgpu/{webgpu.h,wgpu.h}` and the shared library
at `~/.local/wgpu-native/lib/libwgpu_native.so` (plus its versioned symlinks and
any metadata shipped by the release).

Blood clears `CPATH`/`C_INCLUDE_PATH` for native packages, so pass the wgpu
include/library/rpath flags through a compiler wrapper at
`~/.local/bin/wgpu-cc`:

```sh
#!/bin/sh
prefix="$HOME/.local/wgpu-native"
exec clang -DUI_LINUX_HAS_WGPU=1 -I"$prefix/include" -L"$prefix/lib" -Wl,-rpath,"$prefix/lib" "$@"
```

```sh
chmod 0755 ~/.local/bin/wgpu-cc
export BLOOD_CC="$HOME/.local/bin/wgpu-cc"
```

`BLOOD_CC` is needed to build the picker (and for picker `verify.sh`). The
daemon and client do not need wgpu-native. The wrapper bakes an rpath into the
picker binary so it finds `libwgpu_native.so` at runtime without setting
`LD_LIBRARY_PATH`.

### Local Blood source for the picker (`BLOOD_SRC`)

The installed Blood 0.0.19 cannot compile the external fetched `pkg/ui` C
sources inside the root workspace because of header path confinement and
`-fno-gnu-inline-asm`. The root `workspace.blood` therefore contains only
`procheiro-core`, `procheiro-daemon`, and `procheiro-client`.

`procheiro-picker/build.sh` (used by `verify.sh`, the live smoke harnesses, and
the acceptance script) assembles a temporary isolated workspace from:

- `procheiro-core/`, `procheiro-picker/`, and `package.lock` from this repo;
- the local Blood checkout's `pkg/abi`, `pkg/ui`, `pkg/toml`, and optional
  `pkg/verify` (copied from `BLOOD_SRC`, default
  `/home/ulezot/Projects/other/blood`).

Set `BLOOD_SRC` to a local Blood source checkout that has those packages,
together with `BLOOD_CC`:

```sh
export BLOOD_SRC=/path/to/blood
export BLOOD_CC="$HOME/.local/bin/wgpu-cc"
test -d "$BLOOD_SRC/pkg/ui" && test -d "$BLOOD_SRC/pkg/toml" && test -d "$BLOOD_SRC/pkg/abi"
```

The temporary workspace is created under `/tmp/opencode` (override with
`PROCHEIRO_BUILD_TMP`) and removed on exit. The default `BLOOD_SRC` path
`/home/ulezot/Projects/other/blood` is a convenience for this host; set
`BLOOD_SRC` to your local Blood source checkout on other machines (all picker
build, verify, and live scripts honor the override). The root workspace commands
(`blood check`, `blood test`, `blood lint`, and daemon/client builds) do not
include the picker; use the picker scripts below.

### Hyprland session

- An active Hyprland session with `WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`, and
  `HYPRLAND_INSTANCE_SIGNATURE` exported. Hyprland must advertise
  `ext_data_control_manager_v1` or `zwlr_data_control_manager_v1` and support
  layer-shell (`zwlr_layer_shell_v1`). The daemon uses the Hyprland request
  socket only for best-effort source app-id (`class`) attribution; it never
  logs or stores window titles.
- The picker requires a working Vulkan driver and the wgpu-native v29 library
  described above.

## Build

From the repository root:

```sh
blood check
blood test
blood lint

mkdir -p bin
blood build procheiro_daemon.main -o bin/procheiro-daemon
blood build procheiro_client.main -o bin/procheiro-client
```

Build the picker in its isolated workspace (requires `BLOOD_SRC` and
`BLOOD_CC` as above):

```sh
./procheiro-picker/build.sh -o bin/procheiro-picker
```

`procheiro-picker/build.sh` builds only the picker; `verify.sh` runs the picker
health checks and live layer-shell smoke as well:

```sh
BLOOD_SRC=/path/to/blood \
BLOOD_CC="$HOME/.local/bin/wgpu-cc" \
./procheiro-picker/verify.sh
```

`verify.sh` runs `blood check procheiro-picker`, `blood test procheiro-picker`,
`blood lint procheiro-picker`, builds the picker, and runs
`procheiro-picker/live_smoke.sh` against a fake daemon over a temporary Unix
socket. Its temporary workspace is removed on exit. A fresh copy of this repo
excluding `.blood/` builds with these same commands.

## Install

Install the three binaries into `~/.local/bin` (the systemd unit's `ExecStart`
expects `~/.local/bin/procheiro-daemon`):

```sh
install -Dm755 bin/procheiro-daemon ~/.local/bin/procheiro-daemon
install -Dm755 bin/procheiro-client ~/.local/bin/procheiro-client
install -Dm755 bin/procheiro-picker ~/.local/bin/procheiro-picker
```

Make sure `~/.local/bin` is on your `PATH` for `procheiro-client` and
`procheiro-picker` (or invoke them by full path).

## Systemd user unit

The unit lives at `packaging/systemd/procheiro-daemon.service`:

```ini
[Unit]
Description=Procheiro clipboard history daemon
PartOf=graphical-session.target
After=graphical-session.target
ConditionEnvironment=WAYLAND_DISPLAY

[Service]
Type=simple
ExecStart=%h/.local/bin/procheiro-daemon
Restart=on-failure
RestartSec=1
RuntimeDirectory=procheiro
RuntimeDirectoryMode=0700
UMask=0077

[Install]
WantedBy=graphical-session.target
```

It is `Type=simple`, not socket-activated (the daemon must already be running
to capture copies before the first hotkey), stops with
`graphical-session.target`, and only starts when `WAYLAND_DISPLAY` is present
in the user manager environment. Hyprland/UWSM import `WAYLAND_DISPLAY` into the
user manager; check with `systemctl --user show-environment | grep WAYLAND_DISPLAY`.

### Install and enable

```sh
install -Dm644 packaging/systemd/procheiro-daemon.service \
    ~/.config/systemd/user/procheiro-daemon.service
systemctl --user daemon-reload
systemctl --user enable --now procheiro-daemon.service
```

`enable --now` starts the daemon immediately and links it into
`graphical-session.target.wants` so it starts with future graphical sessions.
`ConditionEnvironment=WAYLAND_DISPLAY` skips activation if the unit is started
outside a graphical session (for example over SSH).

### Start, stop, restart, status, logs

```sh
systemctl --user start procheiro-daemon.service
systemctl --user stop procheiro-daemon.service
systemctl --user restart procheiro-daemon.service
systemctl --user status procheiro-daemon.service
journalctl --user -u procheiro-daemon.service -f
```

Stopping the daemon sends `SIGTERM`, which closes the Unix socket and removes
the lock file cleanly; systemd removes the `RuntimeDirectory`. The state
directory under `$XDG_STATE_HOME/procheiro` is intentionally preserved across
restarts.

### Disable and uninstall

```sh
systemctl --user disable --now procheiro-daemon.service
rm -f ~/.config/systemd/user/procheiro-daemon.service
systemctl --user daemon-reload
systemctl --user reset-failed procheiro-daemon.service 2>/dev/null || true

# Optional: remove installed binaries.
rm -f ~/.local/bin/procheiro-daemon \
      ~/.local/bin/procheiro-client \
      ~/.local/bin/procheiro-picker

# Optional: remove history. Deletion is logical, not guaranteed physical erasure.
rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/procheiro"
```

Uninstalling the unit only removes the unit file and stops the service; it
never edits Hyprland, Omarchy, Wayland, or other session configuration. Remove
the state directory only if you want to discard history (see privacy notes
below).

### Verify the unit

```sh
systemd-analyze --user verify ~/.config/systemd/user/procheiro-daemon.service
```

`%h/.local/bin/procheiro-daemon` must exist for `systemd-analyze verify` to
accept `ExecStart`. To verify a checkout before installing, point `HOME` at a
temporary directory containing `.local/bin/procheiro-daemon`:

```sh
tmp=$(mktemp -d /tmp/opencode/proch-unit.XXXXXX)
mkdir -p "$tmp/.local/bin"
cp bin/procheiro-daemon "$tmp/.local/bin/procheiro-daemon"
HOME="$tmp" systemd-analyze --user verify packaging/systemd/procheiro-daemon.service
rm -rf "$tmp"
```

To run the daemon without systemd (for example from a terminal inside your
Hyprland session):

```sh
procheiro-daemon
```

The daemon exits non-zero if `WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`, the state
directory, or a supported data-control protocol is unavailable, and handles
`SIGTERM`/`SIGINT` gracefully.

## Picker usage

Launch `procheiro-picker` from your own Hyprland keybinding or terminal; it
connects to the daemon socket in `$XDG_RUNTIME_DIR/procheiro/procheiro.sock`
and opens a 720×480 overlay layer surface (namespace `procheiro`, exclusive
keyboard focus, no open/close or list animation). Procheiro does not install or
modify keybindings for you. For example, in your own Hyprland Lua configuration
(this file is not touched by Procheiro):

```lua
hl.bind("SUPER + CTRL + V", hl.dsp.exec_cmd("procheiro-picker"))
```

If another clipboard manager already uses that key or runs its own watcher
(Omarchy ships its own `omarchy.clipboard`), review your own binding and
running programs; Procheiro does not disable, configure, or import from other
clipboard managers.

### Keybindings and filters

| Input | Action |
| --- | --- |
| Type | Edit the search field (initial focus is set after the first frame) |
| Enter | Copy the selected entry to the clipboard and close (copy-only; no auto-paste) |
| Up / Down / PageUp / PageDown / Home / End | Move the selection |
| Esc | Clear the active query, filter, regex mode, and case mode; if already clear, close |
| Ctrl+R | Toggle fuzzy/regex search mode |
| Ctrl+I | Cycle smart / case-sensitive / case-insensitive matching |
| Ctrl+/ | Show or hide the preview pane |
| Ctrl+P | Pin or unpin the selected entry |
| Delete | Delete the selected entry (logical deletion) |
| Click a row | Select that entry |
| Filter chips | All, Pinned (`is:pinned`), Text (`type:text`), Links (`type:url`), Images (`type:image`), Files (`type:file`) |

- Enter copies the selected entry through the daemon and closes the picker;
  the previous window receives no automatic paste.
- Image previews are decoded and aspect-fitted on a background worker; uploads
  happen on the main thread. URL previews are offline cards with no metadata or
  favicon fetch.
- The picker reads Omarchy theme tokens from
  `$XDG_STATE_HOME/omarchy/current/theme/colors.toml` and `shell.toml`
  (`[menu]` tokens, resolving `hyprland.*` placeholders app-side), validates
  WCAG contrast, and falls back to built-in dark/light palettes when tokens are
  missing or unreadable. It never writes theme or config files.
- Set `PROCHEIRO_PICKER_TRACE=1` to print non-payload diagnostics to stderr:
  `picker: layer_shell=... theme=... contrast_ok=...` on open and
  `picker: keys=... edits=... action=... entries=... missing=... image=...` on
  close.

## CLI and doctor

Run `procheiro-client` with `--json` or `--human` (default human):

```sh
procheiro-client status
procheiro-client search "query words" [--limit N]
procheiro-client list [--limit N]
procheiro-client copy ID
procheiro-client pin ID [--unpin]
procheiro-client delete ID
procheiro-client pause
procheiro-client resume
procheiro-client clear
procheiro-client doctor
```

- `copy` restores the selected entry through a fresh Wayland data source;
  history stays intact after the source app exits and only changes ownership on
  explicit restore, clear, or another application copying.
- `clear` removes entries, blobs, thumbnails, caches, and any live selection
  still owned by the daemon. It is logical removal, not guaranteed physical
  erasure.
- `doctor` checks the socket connection, daemon version/protocol, state
  directory permissions (`0700`), database schema, Wayland data-control
  availability, and build info. Each line is `PASS <name>: <detail>` or
  `FAIL <name>: <detail>`; it ends with `doctor: all checks passed` or a
  failure count.
- Exit codes: `0` success, `1` internal error, `2` usage/query error, `3`
  daemon unavailable or communication failure, `4` daemon request rejected,
  `5` doctor reported failed checks.
- Output never includes clipboard payloads, previews, credentials, or window
  titles. `--json` errors are written to stderr as `{"code":"...","message":"..."}`.

## Privacy and storage defaults

- **Password-manager hints skipped:** offers containing
  `x-kde-passwordManagerHint` are never persisted; capture fails closed.
- **Pause/incognito:** `procheiro-client pause` stops capture until
  `procheiro-client resume` (the daemon still serves status and history).
- **Primary selection ignored** by default (`capture_primary = false`); only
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
- **No network by default:** the daemon, client, and picker perform no network
  requests at runtime. URL previews are offline (no title/favicon/metadata
  fetch), there is no cloud sync or telemetry, and only local Wayland/Hyprland
  and Unix sockets are used.
- **No host configuration changes:** the binaries do not write Hyprland,
  Omarchy, systemd, or other host configuration. They do not manage other
  clipboard managers. The systemd unit and keybindings are installed manually
  if you choose to use them. Runtime state stays in the XDG state/runtime
  directories; clipboard-backed live tests use temporary `HOME`/XDG
  directories and snapshot host config before and after; the picker fake-daemon
  smoke uses temporary runtime/log files and never touches the clipboard or
  host configuration.

## Acceptance and verification

See [`docs/verification.md`](docs/verification.md) for the exact fresh-build,
acceptance, and systemd unit verification commands and observed results.

Clipboard-backed scripts (`scripts/acceptance.sh`,
`procheiro-daemon/harness/live_daemon_smoke.sh`, and
`procheiro-daemon/harness/live_picker_daemon_smoke.sh`) require an active
Hyprland session (`WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`, reachable
`hyprctl version`), `python3`, and `wl-clipboard` (`wl-copy`, `wl-paste`);
picker-driven scripts also need `wtype`. They use the real clipboard during the
test and clear the test payload on exit; do not run them if clearing the current
clipboard is unacceptable. They use temporary state/runtime/config/home/cache
directories and verify host configuration is unchanged.

The picker fake-daemon smoke (`procheiro-picker/live_smoke.sh`, also run by
`procheiro-picker/verify.sh`) requires `WAYLAND_DISPLAY`, `hyprctl`, `wtype`,
and `python3`, and never reads or writes the real clipboard. Building binaries
additionally requires `blood` (unless prebuilt binaries are supplied where
supported), and picker builds require `BLOOD_SRC` and `BLOOD_CC`.

### End-to-end acceptance

```sh
BLOOD_SRC=/path/to/blood \
BLOOD_CC="$HOME/.local/bin/wgpu-cc" \
./scripts/acceptance.sh
```

With the default paths (`BLOOD_SRC=/home/ulezot/Projects/other/blood`,
`BLOOD_CC=$HOME/.local/bin/wgpu-cc`), those two exports can be omitted.

The acceptance script:

1. Builds `procheiro-daemon` and `procheiro-client` from the root workspace,
   and builds `procheiro-picker` via `procheiro-picker/build.sh` in the
   established isolated workspace. It exits non-zero (2) if `blood`, `BLOOD_CC`,
   `BLOOD_SRC` packages, Hyprland tools, or `WAYLAND_DISPLAY` prerequisites are
   missing. Prebuilt binaries can be supplied with `DAEMON_BIN`, `CLIENT_BIN`,
   and `PICKER_BIN`; when `PICKER_BIN` is set, `BLOOD_SRC`/`BLOOD_CC` are not
   needed.
2. Starts the daemon against owner-only temporary runtime/state/config/home
   directories and checks runtime dir `0700`, state dir `0700`, socket `0600`,
   and database `0600`, and asserts the daemon holds no INET (TCP/UDP/raw)
   sockets.
3. Runs `procheiro-client doctor` and requires the socket, daemon version,
   state permissions, database, Wayland checks, and `doctor: all checks passed`.
4. Copies a unique target text entry and a decoy entry through the real
   clipboard, verifies both are captured and searchable through the CLI.
5. Opens the picker layer on Hyprland, verifies the `procheiro` namespace and
   `layer_shell=true` / valid theme contrast trace, asserts the picker holds no
   INET sockets, types the unique target with `wtype`, presses Enter, verifies
   the picker trace reports focused search and `action=copied`, the layer and
   process exit cleanly, and the clipboard contains the target rather than the
   decoy.
6. Verifies history is intact after copy, runs `clear` and confirms entries,
   bytes, and daemon-owned live selection are gone, stops the daemon gracefully
   with socket/lock removed, and asserts host configuration is unchanged.

On success it prints one line starting with `acceptance ok:`.

### Existing live smoke harnesses

```sh
./procheiro-daemon/harness/live_daemon_smoke.sh
./procheiro-daemon/harness/live_picker_daemon_smoke.sh
./procheiro-picker/live_smoke.sh
```

- `live_daemon_smoke.sh` sources `live_smoke_common.sh`; requires `hyprctl`,
  `wl-copy`, `wl-paste`, `python3`, `blood`, `WAYLAND_DISPLAY`, and
  `XDG_RUNTIME_DIR`; builds daemon/client unless `DAEMON_BIN`/`CLIENT_BIN` are
  supplied. It covers live capture, CLI search/list/copy/restore, clear,
  sensitive hint skip, graceful shutdown, and host config unchanged.
- `live_picker_daemon_smoke.sh` sources `live_smoke_common.sh`; requires
  `hyprctl`, `wtype`, `wl-copy`, `wl-paste`, `python3`, `blood`, and picker
  build prerequisites (`BLOOD_SRC`/`BLOOD_CC`) unless `PICKER_BIN` is supplied;
  accepts `DAEMON_BIN`/`CLIENT_BIN`/`PICKER_BIN`. It covers real daemon +
  picker image preview, search+copy, pin, delete, layer cleanup, and host
  config unchanged.
- `procheiro-picker/live_smoke.sh` does not source `live_smoke_common.sh` and
  never touches the real clipboard. It requires `WAYLAND_DISPLAY`, `hyprctl`,
  `wtype`, and `python3`, plus `blood`/`BLOOD_SRC`/`BLOOD_CC` unless
  `PICKER_BIN` is supplied (it accepts only `PICKER_BIN` among binary
  overrides). It covers the picker against a fake daemon over a temporary Unix
  socket: typed query, Changed-event refresh, copy, image preview upload, and
  layer cleanup.
- `procheiro-picker/verify.sh` runs picker check/test/lint/build and then
  `live_smoke.sh`; it accepts `BLOOD_SRC`, `BLOOD_CC`, and `PROCHEIRO_BUILD_TMP`
  and uses the same fake-daemon, non-clipboard smoke.

Temporary directories default to `/tmp/opencode`: `PROCHEIRO_LIVE_TMP` controls
the run directory for `procheiro-picker/live_smoke.sh` and the
`live_smoke_common.sh`-based scripts, and `PROCHEIRO_BUILD_TMP` controls picker
build workspaces in `build.sh`, `verify.sh`, `live_smoke.sh`,
`live_picker_daemon_smoke.sh`, and `scripts/acceptance.sh`.

### Verification commands and troubleshooting

```sh
# Compiler/toolchain and picker prerequisites
blood --version
clang --version
test -x "$BLOOD_CC" && echo "BLOOD_CC ok"
test -d "$BLOOD_SRC/pkg/ui" && test -d "$BLOOD_SRC/pkg/toml" && echo "BLOOD_SRC ok"

# Blood checks for the root workspace (core/daemon/client)
blood check && blood test && blood lint

# Picker check/test/lint/build + live fake-daemon smoke
./procheiro-picker/verify.sh

# Unit syntax and live daemon diagnostics
systemd-analyze --user verify ~/.config/systemd/user/procheiro-daemon.service
procheiro-client status --json
procheiro-client doctor
PROCHEIRO_PICKER_TRACE=1 procheiro-picker

# Inspect runtime/socket permissions and picker layer
stat -c '%a %n' "$XDG_RUNTIME_DIR/procheiro" "$XDG_RUNTIME_DIR/procheiro/procheiro.sock"
hyprctl layers -j | grep procheiro
```

Common failures:

- **`missing blood on PATH` / `missing BLOOD_CC wrapper` / `BLOOD_SRC=... has no pkg/ui`**: install Blood 0.0.19, create the `~/.local/bin/wgpu-cc` wrapper, and point `BLOOD_SRC` at a local Blood checkout with `pkg/ui`, `pkg/abi`, and `pkg/toml`.
- **`blood: failed to compile ui C sources` or `-fno-gnu-inline-asm`/header confinement errors**: the installed Blood 0.0.19 limitation; use `procheiro-picker/build.sh`/`verify.sh` (isolated workspace with `BLOOD_SRC`) instead of adding the picker to the root workspace.
- **Picker exits with `procheiro-picker: failed to open layer surface`**: no Hyprland/Wayland layer-shell session (or `WAYLAND_DISPLAY` is wrong). Check `hyprctl version` and `WAYLAND_DISPLAY`.
- **Picker shows a missing-renderer error**: built without wgpu-native v29 or without `BLOOD_CC`; verify `~/.local/wgpu-native/include/webgpu` and `~/.local/wgpu-native/lib/libwgpu_native.so`, and build through `BLOOD_CC`.
- **`daemon: Wayland connection failed`**: start inside Hyprland with `WAYLAND_DISPLAY` pointing at the live compositor; verify the compositor advertises data-control (`hyprctl version`, `ext-data-control-v1`/`wlr-data-control`).
- **Systemd unit skipped / inactive with condition failure**: `WAYLAND_DISPLAY` is not in the user manager environment; check `systemctl --user show-environment | grep WAYLAND_DISPLAY`, run inside the graphical session, or import the environment in your session setup. `PartOf=graphical-session.target` stops it on session exit.
- **`daemon: another daemon is already running`**: stop the existing process/unit (`systemctl --user stop procheiro-daemon` or kill the daemon); check `$XDG_RUNTIME_DIR/procheiro/procheiro.lock`. A stale socket from a crashed process is removed automatically, an active lock is not.
- **`state directory permissions are 0644, expected 0700`** in doctor: fix `chmod 700 "${XDG_STATE_HOME:-$HOME/.local/state}/procheiro"` and its subdirectories, then rerun `procheiro-client doctor`.
- **Copied text is not captured**: check `procheiro-client status` (paused?), `doctor`, sensitive marker (`x-kde-passwordManagerHint` is intentionally skipped), primary selection (ignored by default), or an existing clipboard manager competing for selection ownership.
- **`socket unreachable` / daemon unavailable**: ensure the daemon is running in the same `XDG_RUNTIME_DIR` as the client/picker; check `$XDG_RUNTIME_DIR/procheiro/procheiro.sock` mode (`0600`) and `journalctl --user -u procheiro-daemon`.
- **`acceptance.sh` fails prerequisites**: it exits 2 with the missing tool/path; install `wl-clipboard`, `wtype`, `python3`, run inside Hyprland, and export `BLOOD_SRC`/`BLOOD_CC` or pass `PICKER_BIN`.
