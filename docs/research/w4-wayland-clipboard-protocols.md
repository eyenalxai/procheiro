# W4: Wayland clipboard protocols for a focusless clipboard daemon (Hyprland)

> **Do not use as source of truth.** Exploratory research findings only. Verify every claim against current code, pinned source, or primary documentation before relying on it.

Date: 2026-12-23
Status: answered (exhaustive cross-compositor support matrix is partial; see Not found)

## Answer

A clipboard manager that runs in the background cannot use core Wayland clipboard protocols alone. Core `wl_data_device` delivers `selection` only to the client with keyboard focus and makes the offer valid only while that client keeps focus (`wayland.xml:1052-1069`); `wl_data_device.set_selection` also takes a serial from the triggering event (`wayland.xml:971-984`). `wp_primary_selection_unstable_v1` is similarly focus-scoped (keyboard focus for selection events, pointer focus in Hyprland's implementation).

The privileged extension is the per-seat "data control" protocol. The current target should be `ext_data_control_v1` / `ext_data_control_manager_v1` (version 1, wayland-protocols staging), with `wlr_data_control_unstable_v1` / `zwlr_data_control_manager_v1` (version 2, wlr-protocols, explicitly deprecated) as fallback. Hyprland 0.57.0 implements both: `zwlr_data_control_manager_v1` at version 2 (`src/protocols/ProtocolManager.cpp:213`) and `ext_data_control_manager_v1` at version 1 (`:230`). There is no wlr data-control v3 in the current upstream XML; version 2 is the latest interface. Hyprland also implements `zwp_primary_selection_device_manager_v1` version 1 (`ProtocolManager.cpp:214`).

Both data-control protocols work the same way for the daemon: bind the manager, `get_data_device` per `wl_seat`, receive a `data_offer` plus `offer` MIME events followed by `selection`/`primary_selection` (the first `selection` arrives on binding), call `offer.receive(mime, pipe_write_fd)` and read the pipe to EOF, and restore by `create_data_source`, `source.offer(mime)` for each type, then `set_selection`/`set_primary_selection`. The daemon must serve future `source.send` events by writing bytes to the supplied fd and closing it, and must clean up on `source.cancelled`. There is no protocol-level size limit, incremental transfer, client identity, or secret/clear flag in the inspected XML.

Hyprland itself does not persist clipboard data: `CSeatManager::setCurrentSelection` installs a source-destroy listener that resets the selection to NULL, as does `setCurrentPrimarySelection` (`src/seat/SeatManager.cpp:732-788`). Hyprland's own wiki says the data disappears when the source application closes and recommends `wl-clip-persist` for persistence; issue #9638 was closed with "This is a feature of Wayland, not Hyprland." No built-in history/clipboard-manager policy was found in Hyprland source.

Implementing the wire protocol directly in Blood without libwayland is technically possible for this narrow protocol, but not the low-risk first implementation. It requires AF_UNIX connect/sendmsg/recvmsg with `SCM_RIGHTS`, a dense client object-ID table with `wl_display.delete_id` handling, a 32-bit host-endian message codec, and an fd queue that tolerates ancillary data arriving with any byte. Blood 0.0.19 has C FFI (`extern service`, `Ffi { ... }`, `@repr(C)`) but its documented `std` surface has no socket/SCM_RIGHTS/poll APIs, so raw-wire work needs an FFI/C shim anyway. The recommended path is FFI to libwayland-client plus wayland-scanner-generated protocol code (or a small C shim wrapping it) with the clipboard state machine in Blood. Confidence high for Hyprland 0.57.0 and the fetched upstream sources; medium for the broader compositor-support matrix.

## Evidence

All upstream trees were inspected at these commits on 2026-12-23:

- `wayland`: `f2ecaa61a3a82944ae069de5413104ab7ba2109f`, version `1.26.90`, 2026-10-27.
- `wayland-protocols`: `18c75ca1ac8eb1aaa5f9ef0bb0ceaf01bf4fec95`, version `1.50`, 2026-12-10.
- `wlr-protocols`: `1106a4a1c57562ddd438c547da4c0d6dc150d624`, 2026-10-16.
- `wl-clipboard`: `5ec4f89937614abe70f49f93c79b0d97716487fd`, meson version `2.3.0`, 2026-09-15.
- `Hyprland`: `34a022239b08a9b62b02cf1edba0ade660db2e10`, `VERSION` `0.57.0`, 2026-12-22.
- `wlroots`: `fb74a500fe0b0fb1b66847f4e0da7cec9e23c536`, version `0.21.0-dev`, 2026-12-23.
- `sway`: `c7aa14ea3c1f62ab715a0ec9af8406f3e3a8e03b`, version `1.13-dev`, 2026-12-20.

### 1. Core Wayland clipboard model and why focus matters

- Core globals/interfaces and versions in `wayland/protocol/wayland.xml` (commit `f2ecaa6`, v1.26.90): `wl_data_offer` version 4 at `:571`, `wl_data_source` version 4 at `:764`, `wl_data_device` version 4 at `:919`, `wl_data_device_manager` version 4 at `:1080`.
- `wl_data_device.set_selection(source, serial)` asks the compositor to set the selection and takes the serial of the event that triggered it (`wayland.xml:971-984`). `wl_data_device.data_offer` precedes `selection` and each `data_offer.offer` MIME event (`wayland.xml:986-997`, `:641-647`).
- Focus requirement: `wl_data_device.selection` is sent "immediately before receiving keyboard focus and when a new selection is set while the client has keyboard focus"; the offer is valid until a new offer/NULL **or until the client loses keyboard focus** (`wayland.xml:1052-1069`). `wl_data_device.start_drag`/`enter`/`leave`/`motion`/`drop` are the drag-and-drop side (`wayland.xml:933-1050`), not needed by a clipboard manager; data-control protocols omit DND entirely (see below).
- Receiving core data: `wl_data_offer.receive(mime_type, fd)` transfers through the passed fd; the source writes the requested representation and closes it; the receiver reads until EOF and closes its end; the request may happen multiple times for different MIME types (`wayland.xml:613-633`). Source side: `wl_data_source.offer(mime)` adds offered types, `wl_data_source.send(mime, fd)` requests data, and `cancelled` invalidates the source (`wayland.xml:779-837`).
- Primary selection (`wp_primary_selection_unstable_v1`): protocol name at `wayland-protocols/unstable/primary-selection/primary-selection-unstable-v1.xml:2`; interfaces are `zwp_primary_selection_device_manager_v1` version 1 (`:70`), `zwp_primary_selection_device_v1` (`:100`), `zwp_primary_selection_offer_v1` (`:145`), `zwp_primary_selection_source_v1` (`:187`). The description says the primary selection is an X-style selection where selecting text allows copying elsewhere; clients set it through the device and a NULL source unsets it (`primary-selection-unstable-v1.xml:26-38`).
- Primary-selection focus: "When the primary selection changes, the client with the keyboard focus will receive `wp_primary_selection_device.selection` events. Only the client with the keyboard focus will receive such events with a non-NULL offer. Across keyboard focus changes, previously focused clients receive NULL offers" (`primary-selection-unstable-v1.xml:45-50`). `set_selection` takes a serial of the triggering event (`:100-110`); source disappearance is explicitly documented: during a transfer, if the owner disappeared, the reader receives a selection event with a NULL offer as a hint to finish reads (`:60-64`). Primary data transfer uses `zwp_primary_selection_offer_v1.receive(mime, fd)` with pipe/EOF semantics (`:154-168`).
- The core fallback for a background tool is a focus hack: wl-clipboard briefly pops up a tiny transparent surface so it gains keyboard focus and receives `selection` events (`wl-clipboard/data/wl-clipboard.1:177-184`; `wl-clipboard/src/wl-paste.c:537-550`). The core `wl_data_device` device reports `needs_popup_surface = 1` while data-control devices report `0` (`src/types/device.c:115-130`, `:272`, `:349`). `wl-paste --watch` refuses the popup fallback and requires data-control (`src/wl-paste.c:537-540`; `src/util/misc.c:51-63`). This is why a background watcher needs data-control.
- Hyprland's core implementation follows the focus-scoped delivery model: `CWLDataDeviceProtocol::setSelection`/`updateSelection` send selection only to the client owning `Seat::mgr()->state().keyboardFocusResource` (`Hyprland/src/protocols/core/DataDevice.cpp:553-604`), and `CPrimarySelectionProtocol::setSelection`/`updateSelection` send primary selection only to the client owning `pointerFocusResource` (`src/protocols/PrimarySelection.cpp:272-320`).
- Implementation nuance: Hyprland's core `wl_data_device.set_selection` and `zwp_primary_selection_device_v1.set_selection` handlers accept a serial argument but do not validate it (`DataDevice.cpp:304-318`; `PrimarySelection.cpp:114-137`). The spec still requires the serial; do not rely on this Hyprland leniency if portability matters.
- `wl_data_device_manager.dnd`: core DND uses `start_drag`, `enter`, `leave`, `motion`, `drop` plus `wl_data_source.set_actions` / `wl_data_offer.set_actions` / `finish` and `dnd_action` values (`wayland.xml:933-1050`, `:651-761`, `:841-915`). Data-control has no DND requests/events at all (`ext-data-control-v1.xml:41-275`; `wlr-data-control-unstable-v1.xml:47-280`), and Hyprland skips DND offers when fanning out selection changes (`DataDeviceWlr.cpp:294-301`; `ExtDataDevice.cpp:291-298`).

### 2. Protocol comparison

#### 2.1 `wlr-data-control-unstable-v1` (`zwlr_*`)

- Protocol XML name `wlr_data_control_unstable_v1` (`wlr-protocols/unstable/wlr-data-control-unstable-v1.xml:2`, commit `1106a4a`, 2026-10-16). Warning says experimental/backward-incompatible changes possible (`:34-41`), and explicitly: "This protocol is deprecated and not intended for production use. For clipboard management, use the ext-data-control-v1 protocol." (`:43-44`).
- `zwlr_data_control_manager_v1` version **2** (`:47`). Requests: `create_data_source(id)` (`:53-59`), `get_data_device(id, seat)` (`:61-67`), `destroy` (`:69-74`).
- `zwlr_data_control_device_v1` version **2** (`:77`). Requests: `set_selection(source nullable)` (`:84-97`), `destroy` (`:99-103`); `set_primary_selection(source nullable)` **since version 2** (`:167-183`). Events: `data_offer(id)` (`:105-117`), `selection(offer nullable)` (`:119-136`), `finished` (`:138-143`), `primary_selection(offer nullable)` **since 2** (`:147-165`). Error `used_source` since 2 (`:185-188`).
- Initial state: the first `selection` event is sent upon binding `zwlr_data_control_device_v1` (`:131-133`); if the compositor supports primary selection, the first `primary_selection` event is sent on bind (`:159-161`). The `selection`/`primary_selection` offer is valid until a new offer or NULL (`:126-129`, `:154-157`).
- `zwlr_data_control_source_v1` version 1 (`:191`): `offer(mime_type)` (`:204-214`; protocol error `invalid_offer` if after `set_selection`, `:199-211`), `destroy` (`:216-220`); events `send(mime_type, fd)` (`:222-229`) and `cancelled` (`:231-238`).
- `zwlr_data_control_offer_v1` version 1 (`:241`): `receive(mime_type, fd)` (`:249-265`), `destroy` (`:267-271`), event `offer(mime_type)` (`:273-279`). Receiving semantics are the same pipe/EOF semantics as core (`:249-260`).
- The docs describe data-control as "a privileged client" that can "manage the current selection and take the role of a clipboard manager" (`:29-32`).

#### 2.2 `ext-data-control-v1` (`ext_*`)

- Protocol XML name `ext_data_control_v1` (`wayland-protocols/staging/ext-data-control/ext-data-control-v1.xml:2`, commit `18c75ca`, v1.50). It is in `staging` (`wayland-protocols/meson.build:59`), and the XML warns it is "currently in the testing phase. Backward compatible changes may be added together with the corresponding interface version bump. Backward incompatible changes can only be done by creating a new major version" (`ext-data-control-v1.xml:35-38`).
- `ext_data_control_manager_v1` version **1** (`:41`). Requests: `create_data_source(id)` (`:47-53`), `get_data_device(id, seat)` (`:55-61`), `destroy` (`:63-68`).
- `ext_data_control_device_v1` version **1** (`:71`). Requests: `set_selection(source nullable)` (`:78-91`), `destroy` (`:93-97`), `set_primary_selection(source nullable)` (`:162-178`, present from version 1). Events: `data_offer(id)` (`:99-111`), `selection(offer nullable)` (`:113-131`), `finished` (`:133-138`), `primary_selection(offer nullable)` (`:140-160`). Error `used_source = 1` (`:180-183`). First `selection` on binding (`:126-128`); first `primary_selection` on binding if compositor supports primary selection (`:154-156`). A new selection event makes the previous selection ignored even if the client did not destroy the old offer (`:123-124`, `:150-152`).
- `ext_data_control_source_v1` version 1 (`:186`): `offer(mime_type)` (`:199-209`; `invalid_offer` if offered after `set_selection`, `:194-206`), `destroy` (`:211-215`); events `send(mime_type, fd)` (`:217-224`) and `cancelled` (`:226-233`).
- `ext_data_control_offer_v1` version 1 (`:236`): `receive(mime_type, fd)` (`:244-260`), `destroy` (`:262-266`), event `offer(mime_type)` (`:268-274`).
- `set_selection` / `set_primary_selection` say a source may not be reused in any further selection request and reusing "triggers the used_source protocol error"; NULL unsets; the compositor ignores `set_primary_selection` if it does not support primary selection (`:78-91`, `:162-178`).

#### 2.3 Differences that matter to a daemon

- Namespace/version: `ext_data_control_v1` is the standardized staging successor, manager/device version 1 with primary selection present from v1; `wlr_data_control_unstable_v1` is the experimental, now-deprecated wlroots protocol, manager/device version 2, with primary selection/`set_primary_selection`/`used_source` added in version 2 (`wlr-data-control-unstable-v1.xml:47`, `:77`, `:145-188`; `ext-data-control-v1.xml:41`, `:71`, `:140-183`). Semantically the request/event sets and pipe-based transfer are essentially the same; the ext XML additionally states that the previous selection offer is ignored after a new selection.
- Status: wlr is deprecated in its XML (`wlr-data-control-unstable-v1.xml:43-44`) and wlroots' own header says "Deprecated: this protocol is legacy and superseded by ext-data-control-v1. The implementation will be dropped in a future wlroots version." (`wlroots/include/wlr/types/wlr_data_control_v1.h:15-20`). Ext is still staging/testing (`ext-data-control-v1.xml:35-38`), so a future minor version bump is possible, but it is the intended successor and the one to target first.
- Hyprland support: Hyprland 0.57.0 constructs `CDataDeviceWLRProtocol(&zwlr_data_control_manager_v1_interface, 2, "DataDeviceWlr")` (`Hyprland/src/protocols/ProtocolManager.cpp:213`) and `CExtDataDeviceProtocol(&ext_data_control_manager_v1_interface, 1, "ExtDataDevice")` (`:230`). Its CMake generates the wlr protocol from its bundled `protocols/wlr-data-control-unstable-v1.xml` (also version 2 at `:44`) and the ext protocol from `staging/ext-data-control/ext-data-control-v1.xml` (`Hyprland/CMakeLists.txt:575`, `:623`). Hyprland implements both handlers: `DataDeviceWlr.cpp:104-171` (device selection/primary selection) and `ExtDataDevice.cpp:104-171`; offer receive is `DataDeviceWlr.cpp:14-29` / `ExtDataDevice.cpp:14-29`; source send/cancelled is `DataDeviceWlr.cpp:80-98` / `ExtDataDevice.cpp:80-98`; fan-out `setSelection` is `DataDeviceWlr.cpp:294-318` / `ExtDataDevice.cpp:291-315`.
- Hyprland ext-data-control was added by PR #11323 "protocols: implement ext-data-control", merged 2025-08-15 (`https://github.com/hyprwm/Hyprland/pull/11323`; merge commit `aaedce596ec27742ea8f00a20607913e8a3e83db`). Current HEAD advertises ext version 1 and wlr version 2; no wlr v3 exists in the current upstream XML (`wlr-protocols/unstable/wlr-data-control-unstable-v1.xml:47`). Answer to "does Hyprland implement v1/v2/v3": it advertises the maximum published wlr interface version **2** (not v1-only, and v3 does not exist upstream) and ext **v1**.
- wlroots provides `wlr_ext_data_control_manager_v1_create(display, version)` with `EXT_DATA_CONTROL_MANAGER_VERSION 1` (`wlroots/types/wlr_ext_data_control_v1.c:11`, `:679-693`). Sway master (1.13-dev) creates both `wlr_data_control_manager_v1_create` and `wlr_ext_data_control_manager_v1_create(server->wl_display, 1)` (`sway/sway/server.c:535-544`).
- Other compositors: not exhaustively verified from source in this pass. A secondary comparison table reports KWin, COSMIC, labwc, and Hyprland offering ext-data-control-v1, Sway 1.11 offering both (older Sway 1.9 only wlr), GNOME absent, and KWin offering ext (`https://lamco.ai/products/lamco-dsi-tools/interfaces/ext-data-control-v1/`, published capture 2026-11-27/28; and `https://wayfolio.github.io/p/ext_data_control_v1.html`, both **secondary**). Treat those rows as leads, not source-of-truth; Hyprland and current Sway/wlroots are the primary-verified ones here.

#### 2.4 Primary selection under data-control and standalone

- Standalone primary-selection protocol is `wp_primary_selection_unstable_v1` (also in `wayland-protocols/unstable/primary-selection`, `wayland-protocols/meson.build:39`). Hyprland exposes `zwp_primary_selection_device_manager_v1` version 1 (`ProtocolManager.cpp:214`), but in `CPrimarySelectionDevice::setSetSelection` it checks config `misc:middle_click_paste`; when disabled it clears primary selection and ignores requests (`Hyprland/src/protocols/PrimarySelection.cpp:114-121`). The config default is `true` (`src/config/values/ConfigValues.cpp:612`).
- Under data-control, primary selection is not a separate protocol bind: the same manager/device carries both regular and primary selections. `zwlr_data_control_device_v1` added `primary_selection` event and `set_primary_selection` request at version 2 (`wlr-data-control-unstable-v1.xml:147-183`); `ext_data_control_device_v1` has them in version 1 (`ext-data-control-v1.xml:140-178`). Hyprland's data-control devices send initial regular and primary selections on `get_data_device` (`DataDeviceWlr.cpp:156-159`; `ExtDataDevice.cpp:156-159`) and route `set_primary_selection` to `Seat::mgr()->setCurrentPrimarySelection` (`DataDeviceWlr.cpp:130-145`; `ExtDataDevice.cpp:130-145`). `CSeatManager::setCurrentPrimarySelection` fans out to `PROTO::primarySelection`, `PROTO::dataWlr`, and `PROTO::extDataDevice` (`SeatManager.cpp:761-788`).
- Code observation: Hyprland's data-control `setSetPrimarySelection` handlers do not check `misc:middle_click_paste`, unlike the standalone `PrimarySelection.cpp:114-121` path (`DataDeviceWlr.cpp:130-145`; `ExtDataDevice.cpp:130-145`). Do not assume the config gate applies uniformly if primary selection behavior matters.
- wl-clipboard's primary-selection protocol preference is ext-data-control first, then wlr-data-control only if its bound version is >= 2, then `zwp_primary_selection_device_manager_v1`, then legacy `gtk_primary_selection_device_manager` (`wl-clipboard/src/types/registry.c:188-210`). It binds `zwp_primary_selection_device_manager_v1` at version 1 (`:78-80`). Since the mere presence of wlr data-control does not imply primary support before v2, wl-clipboard checks the bound wlr version and, for ext/wlr, probes support by waiting for the initial primary selection event during a roundtrip (`src/types/device.c:204-230`, `:281-307`).

#### 2.5 wl-clipboard: detection, flags, watch behavior

- Protocol detection/binding: `wl_clipboard/src/types/registry.c` binds `wl_data_device_manager` v1 (`:72`), `zwp_primary_selection_device_manager_v1` v1 (`:78-80`), `gtk_primary_selection_device_manager` v1 (`:74-76`), `zwlr_data_control_manager_v1` at `min(version, 2)` (`:82-84`), and `ext_data_control_manager_v1` at v1 (`:86-88`). Summary of binds: wlr `version > 2 ? 2 : version`; ext `1`.
- Manager selection: for the regular clipboard it prefers ext-data-control, then wlr-data-control, then core `wl_data_device_manager` (`registry.c:156-172`). For primary selection it also tries ext first, then wlr only if bound version >= 2, then `zwp_primary_selection`, then `gtk_primary_selection` (`:174-214`). (The comment at `:174` says "We also prefer wlr-data-control" before the code tries ext first; the code is the operative behavior.)
- Build detection: wl-clipboard bundles its own `wlr-data-control-unstable-v1.xml` (`src/protocol/meson.build`) and only enables ext-data-control when the system wayland-protocols is >= 1.39 (`wl-clipboard/meson.build`, `protocols` section); the exact line number is in the meson file rather than the source; the generated protocol names are `wlr-data-control.h` and `ext-data-control.h` (`src/protocol/meson.build`).
- `wl-paste --list-types` (`-l`): prints each offered MIME type one per line, then exits 0 (`wl-paste.c:287-292`; man `wl-clipboard/data/wl-clipboard.1:86-88`).
- `wl-paste --type mime` (`-t`): sets explicit type; classification accepts specific MIME types, generic names like `text`/`image`, and falls back through exact, prefix, `text/plain;charset=utf-8`, `text/plain`, any text, then any (`wl-paste.c:66-176`; man `:64-70`). If no explicit type is given, it infers a type from the extension of the file `stdout` points to (`wl-paste.c:493-497`, using `infer_mime_type_from_name`) and otherwise applies the same preference chain (`:157-174`). `--list-types` bypasses type selection.
- `wl-paste --no-newline` (`-n`): suppresses appending `\n` after pasted content; it is automatically enabled for non-text MIME types (`wl-paste.c:305-308`) and effectively in `--watch` mode because newline output is guarded by `!options.watch` (`:352-357`; man `:59-62`). Text heuristics are in `src/util/string.c:24-56` (`text/`, `TEXT`, `STRING`, `UTF8_STRING`, json/script/xml/yaml/csv/ini, pgp keys).
- `wl-paste --watch command...` (`-w`): loops via `wl_display_dispatch` (`wl-paste.c:552`); on every `selection` event (including NULL) it invokes `selection_callback` (`:255-366`). For a non-NULL offer it classifies MIME types, chooses one type via `mime_type_to_request`, creates a pipe, calls `offer_receive(offer, mime, pipefd[1])`, flushes the Wayland connection, closes its copy of the write end, then `fork()`/`execvp()` the watch command with the pipe read end as stdin and environment `CLIPBOARD_STATE` and `CLIPBOARD_TYPE` (`:310-342`, `:186-227`; man `:90-98`). For NULL it runs the command with `/dev/null` and `CLIPBOARD_STATE=nil` (`:272-282`). `CLIPBOARD_STATE` can be `data`, `nil`, `clear`, `sensitive` (man `:126-160`); code currently emits `data`/`sensitive`/`nil` and never `clear` (man `:156-160`). `CLIPBOARD_STATE=sensitive` is set when `x-kde-passwordManagerHint` is present among MIME types (`wl-paste.c:103-110`, `:338-341`); the code comment notes it only checks presence, not whether the value is `secret` vs `public` (`:103-110`).
- `--watch` command runs **synchronously**: `selection_callback` calls `run_paste_command`, which `waitpid`s for the child before returning (`wl-paste.c:195-226`, `:342`). While the command runs, Wayland event dispatch is blocked, so events queue and can be coalesced/lost from the watcher's perspective. There is no debounce timer; every selection event starts a command. If no suitable MIME type exists in watch mode, it destroys the offer and returns without running the command (`:297-302`).
- Watch requires data-control: `wl-paste` calls `complain_about_watch_mode_support` when the selected device still needs a popup surface (`:537-540`), which only core `wl_data_device` does (`src/types/device.c:115-130` vs data-control `:272`, `:349`); the error checks for `HAVE_WLR_DATA_CONTROL` or `HAVE_EXT_DATA_CONTROL` (`src/util/misc.c:51-63`).
- `--seat name` (`-s`): selects a seat by `wl_seat.name` (seat bound at version 2, `registry.c:90-97`); `registry_find_seat` matches name or picks arbitrarily if omitted (`registry.c:216-231`; man `:72-84`). Multi-seat Wayland configurations have separate clipboards per seat.
- `wl-copy` behavior relevant to a restoring daemon: it creates a source, offers the specified type plus generic text types `text/plain`, `text/plain;charset=utf-8`, `TEXT`, `STRING`, `UTF8_STRING` when applicable, plus `x-kde-passwordManagerHint` if `--sensitive` (`wl-copy.c:300-318`); serves `secret`/`public` for the hint (`src/types/copy-action.c:75-87`); ignores SIGPIPE (`wl-copy.c:208-214`); on `--clear` sets selection to NULL; forks to background after setting selection and exits on `source.cancelled` (`:50-101`, `copy-action.c:35-59`, `:161-187`); `--paste-once` exits after the first data paste (`wl-copy.c:97-101`). Man notes `wl-copy` does not validate that a requested type was offered and serves the same data for any MIME type (`wl-clipboard.1:215-217`).

### 3. Protocol mechanics a daemon must implement

#### 3.1 Event loop and bind sequence

- Connect to `$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY` (default `wayland-0`), absolute paths supported since Wayland 1.15, or use an inherited fd via `WAYLAND_SOCKET` (`wayland/doc/book/src/Protocol.md:60-68`; `wayland/src/wayland-client.c:1158-1224`). Use the display fd in an event loop; `wl_display_get_fd`, `wl_display_prepare_read`, `wl_display_read_events`, `wl_display_dispatch_pending`, `wl_display_flush` are the libwayland nonblocking APIs (`wayland/src/wayland-client-core.h:240-317`). Never block in a clipboard callback on a child process or a large write/read; wl-clipboard's `waitpid` behavior above is the anti-pattern for a daemon.
- Get registry with `wl_display.get_registry`, then `wl_display.sync`/`wl_callback.done` roundtrip (wl-clipboard uses `wl_display_roundtrip`, `wl-paste.c:507-513`). `wl_display` is object id 1; `wl_display.sync` creates a `wl_callback` whose `done` event is the barrier; `wl_registry` emits `global` for existing/new globals and `global_remove` for removed ones, and `bind` binds one (`wayland.xml:31-195`). A bound `wl_seat` at version >= 2 emits `name` for `--seat` selection (`wayland.xml:2117`; `wl-clipboard/src/types/registry.c:90-97`).
- Bind `ext_data_control_manager_v1` version 1 if advertised, else `zwlr_data_control_manager_v1` version `min(advertised, 2)` (wl-clipboard binds wlr capped at 2, `registry.c:82-84`). If neither is advertised, fail clearly (core `wl_data_device` cannot watch without focus/popup hack). Then for the configured seat(s), call `get_data_device(new_id, seat)`.
- On `get_data_device`, the compositor sends initial selection state: first `selection` on binding (`ext-data-control-v1.xml:126-128`; `wlr-data-control-unstable-v1.xml:131-133`), and initial `primary_selection` if supported (`ext-data-control-v1.xml:154-156`; `wlr-data-control-unstable-v1.xml:159-161`). Hyprland implements this by calling `sendInitialSelections()` (`DataDeviceWlr.cpp:156-159`, `:198`; `ExtDataDevice.cpp:156-159`, `:198`); wlroots sends selection and primary selection when the device is created (`wlroots/types/wlr_ext_data_control_v1.c:629-638`). Do a roundtrip/barrier after `get_data_device` to capture the startup snapshot; no polling mechanism exists (`Protocol.md:41-46`).
- Handshake order for each offer: `data_offer(id)` creates the offer object; one `offer(mime)` event follows per MIME type; then `selection(offer)` or `primary_selection(offer)` announces which selection it is (`ext-data-control-v1.xml:99-131`, `:140-160`; `wlr-data-control-unstable-v1.xml:105-136`, `:147-165`). Because of strict event ordering, the MIME list is complete by the time `selection` arrives: collect offer MIME events in a pending map and finalize on `selection`. On a new selection, destroy the previous offer; a NULL selection means the selection was cleared/lost. Handle `finished` on a device by destroying the device and re-binding/reconnecting (`ext-data-control-v1.xml:133-138`; `wlr-data-control-unstable-v1.xml:138-143`).
- Per-seat state: Wayland has one data device per seat (`get_data_device` takes a `wl_seat`), and clipboards are per-seat (`wl-clipboard.1:72-84`). A manager should create a device per seat it cares about; a single-seat daemon can bind one seat. Multiple offers can coexist transiently (regular vs primary, and old/new offers during changes); tag each offer by `(seat, kind, offer_id)` and destroy stale offers when superseded.

#### 3.2 Capturing an offer: pipes, fds, draining, size, races

- `receive(mime_type, fd)` semantics: create a pipe, pass the write end to `offer.receive` (compositor duplicates it and forwards a write fd to the source via `source.send`), flush the Wayland socket, close your local copy of the write end, and read the read end until EOF then close it. The XML says the transfer uses the passed fd, "typically created with the pipe system call", the source writes and closes, and the receiver reads until EOF and closes its end (`ext-data-control-v1.xml:244-260`; `wlr-data-control-unstable-v1.xml:249-265`; `wayland.xml:613-633`). `wl-clipboard` follows exactly this sequence (`wl-paste.c:310-337`).
- Use `pipe2(O_CLOEXEC | O_NONBLOCK)` (or equivalent) and integrate the read end with your event loop; do not block the Wayland dispatch loop. You can use a memfd or regular file only if you understand that EOF semantics differ from a pipe (a pipe gives EOF when all write ends close); `eventfd` is a counter, not a byte stream, and is unsuitable for arbitrary clipboard bytes. The protocol only promises a writable/readable fd; the pipe is the standard interoperable choice.
- Always close every fd you create or receive. If you decide not to read an offer, close the read end promptly so the source's writes fail/terminate instead of filling the pipe and blocking the source. `wl-copy` ignores SIGPIPE (`wl-copy.c:208-214`); a source may not, so a slow/abandoned reader can hurt the source app.
- No size limit / no incremental API: the inspected XML has no size field or length prefix; `receive` transfers one representation until EOF, and may be called multiple times for different MIME types (`ext-data-control-v1.xml:244-260`; `wayland.xml:613-633`). A source can stream arbitrarily much data. Implement a configurable per-offer byte cap and time cap; stream to a temp file/content-addressed blob rather than holding huge images in memory; when the cap is hit, close the read fd, mark capture truncated/discarded, and avoid storing a partial blob as a valid clipboard entry. You can request multiple MIME types by issuing separate `receive` calls, each with its own pipe, but each costs a transfer and source work; filter aggressively.
- Race: source dies before/during read. The primary-selection spec explicitly says if the owner disappeared during transfer, the reader gets a selection event with NULL offer as a hint to finish reads (`primary-selection-unstable-v1.xml:60-64`). For data-control, the XML says offers are valid until a new offer or NULL (`ext-data-control-v1.xml:113-131`; `wlr-data-control-unstable-v1.xml:119-136`) and sources receive `cancelled` when replaced (`ext-data-control-v1.xml:226-233`). Implementations close/inert stale offers: wlroots `offer_handle_receive` closes the passed fd when the offer or seat source is NULL (`wlroots/types/wlr_ext_data_control_v1.c:240-268`); Hyprland marks offers dead when selection changes (`DataDeviceWlr.cpp:294-301`; `ExtDataDevice.cpp:291-298`) and its receive handler closes the fd via `CFileDescriptor` and returns when `m_dead` (`DataDeviceWlr.cpp:14-29`; `ExtDataDevice.cpp:14-29`). Hyprland also resets selection to NULL when the source resource is destroyed (`SeatManager.cpp:752`, `:781`). Daemon rule: on any new selection/NULL for that kind/seat, invalidate in-flight captures for the previous offer; still drain/close their read fds (or discard) and never commit partial bytes; reconcile by waiting for EOF or close. Do not assume `receive` itself returns data synchronously; it is asynchronous through the pipe.
- `source.send` side while serving a restore: write requested bytes to the fd, handle partial writes and `EPIPE`/`SIGPIPE`, close the fd when done. Do not do a blocking multi-megabyte write inside the Wayland dispatch callback; queue the transfer or use a worker/nonblocking fd and a bounded buffer. Hyprland/wlroots close their copy of the fd after queueing `send` (`wlroots/types/wlr_ext_data_control_v1.c:126-132`, `:173-180`; Hyprland `DataDeviceWlr.cpp:80-98`), so the source client owns the write lifetime. `wl-copy`'s blocking `cat` + `waitpid` in `do_send` is acceptable for a one-shot CLI but noted as a potential DoS in its source (`copy-action.c:89-123`).

#### 3.3 Restoring/owning the clipboard with a source

- Create a source with `create_data_source`, add every MIME type via `source.offer(mime)` **before** calling `set_selection`; offering after selection is protocol error `invalid_offer` (`ext-data-control-v1.xml:194-209`; `wlr-data-control-unstable-v1.xml:199-214`). Then call `device.set_selection(source)` (or `set_primary_selection(source)`); passing NULL unsets (`ext-data-control-v1.xml:78-91`, `:162-178`; `wlr-data-control-unstable-v1.xml:84-97`, `:167-183`).
- A source can be used only once; reusing a source in a later `set_selection`/`set_primary_selection` is the `used_source` protocol error (`ext-data-control-v1.xml:83-90`, `:180-183`; `wlr-data-control-unstable-v1.xml:89-91`, `:185-188`). Create a fresh source for every restore. (Hyprland's data-control handler only logs a warning and accepts a reused source, `DataDeviceWlr.cpp:121-127`, `:138-144`; wlroots posts `used_source` for ext, `wlroots/types/wlr_ext_data_control_v1.c:353-361`. Follow the spec, not Hyprland's leniency.)
- While the source is active, the compositor sends `source.send(mime, fd)` whenever any client pastes, and `source.cancelled` when the selection is replaced/unset (`ext-data-control-v1.xml:217-233`; `wlr-data-control-unstable-v1.xml:222-238`). Keep the source object alive until cancelled; on `cancelled` clean up and destroy it. `wl-copy` is a minimal reference implementation: it forks to stay alive serving `send` events and exits on `cancelled` (`wl-copy.c:50-101`, `:205-335`).
- To persist after the source app quits: capture the entry (bytes + MIME list) when the source app's offer is present; when the selection becomes NULL (or the app's source is cancelled/destroyed), re-serve from the daemon: create a source, re-offer saved MIME types (and the sensitive hint if saved), call `set_selection`. Hyprland resets selection to NULL on source destruction (`SeatManager.cpp:732-759`), so a NULL selection is the trigger for restore-on-source-exit. Hyprland's wiki explicitly says clipboard data disappears when the source app closes and `wl-clip-persist` fixes it (`https://wiki.hypr.land/0.57.0/useful-utilities/clipboard-managers/`, last updated 2026-08-29); issue #9638 ("Clipboard contents are erased after closing the client") was closed on 2025-03-16 with comments that this is Wayland behavior, not a Hyprland bug (`https://github.com/hyprwm/Hyprland/issues/9638`).
- Self-echo hazard: when the daemon calls `set_selection`, the compositor broadcasts a new selection to every data-control device, including the daemon's own device (Hyprland `setCurrentSelection` loops all `PROTO::dataWlr`/`extDataDevice` devices, `SeatManager.cpp:749-755`; `DataDeviceWlr.cpp:315-317`; `ExtDataDevice.cpp:312-314`). Ignore the selection event corresponding to your own restore (e.g., set a `self_restoring`/expected-content state and skip capture; compare content hash if needed). Eagerly calling `set_selection` the instant a new external offer arrives replaces the app's source immediately (compositor sends it `cancelled`) and can break paste-once/sensitive semantics; restoring on NULL (source exit) or only on explicit user restore avoids that. If you want to own the clipboard continuously, you must capture first and only then replace, and accept that the original source sees cancellation.
- Unsetting/clearing: `set_selection(NULL)` unsets (`ext-data-control-v1.xml:87-90`). There is no distinct protocol flag for explicit clear vs empty; `wl-copy --clear` just sets NULL source (`wl-copy.c:51-53`, `:257`). `wl-paste --watch` maps NULL to `CLIPBOARD_STATE=nil`, never `clear` (man `wl-clipboard.1:156-160`).

#### 3.4 Sensitive data and MIME hints

- No protocol-level secret/sensitive/clear hint was found in `wayland.xml`, `ext-data-control-v1.xml`, `wlr-data-control-unstable-v1.xml`, or `primary-selection-unstable-v1.xml` (searched the XMLs for hint/secret/sensitive/clear; none). wl-clipboard's man page says the existing Wayland clipboard protocols do not let it identify when `clear` or `sensitive` should be set (`wl-clipboard/data/wl-clipboard.1:152-160`).
- De facto convention: `x-kde-passwordManagerHint` as an extra offered MIME type. `wl-copy --sensitive` offers it alongside content (`wl-copy.c:315-317`), and when requested writes `"secret"` if sensitive else `"public"` (`copy-action.c:75-87`). `wl-paste` classifies an offer as sensitive when the pseudo-MIME is present; its comment acknowledges it should check for `"secret"` vs `"public"` but currently treats presence as enough (`wl-paste.c:103-110`; env `CLIPBOARD_STATE=sensitive`, `:338-341`; man `:146-160`). A daemon can detect the hint from the offer MIME list and optionally request its value to distinguish secret/public; treat it as a hint, not a security boundary.
- A restoring daemon that persists such an entry should decide whether to preserve the hint in the new source (re-offer `x-kde-passwordManagerHint` and serve the saved value if it wants other watchers to keep treating it as sensitive) or refuse to persist/restore sensitive entries (common clipboard-manager policy). Hyprland has no built-in secret handling; its wiki only describes external managers (`cliphist`, `clipse` "sensitive content handling", etc.) (`Hyprland wiki clipboard-managers`, 2026-08-29).

#### 3.5 MIME negotiation and multiple types

- Wayland sources advertise a set of MIME types and serve each representation on demand; the receiver chooses one `mime_type` per `receive` call (`ext-data-control-v1.xml:199-260`). There is no priority order in the protocol; preference is entirely a client convention.
- wl-clipboard's preference for output (useful as a reference): if explicit type: `text` maps to `text/plain;charset=utf-8` → `text/plain` → any text; a type containing `/` or starting uppercase is tried exact; otherwise exact then prefix match; inferred type tries inferred, then `text/plain;charset=utf-8`, `text/plain`, any text, any; default tries the same text-first chain then any offered MIME (`wl-paste.c:143-176`). Text detection heuristics are `src/util/string.c:24-56`. wl-clipboard requests only **one** MIME type per paste/watch event (`wl-paste.c:294-324`).
- For a history/persistence daemon, a good policy is: filter offers by configured MIME allowlist/preferences (e.g., `text/plain;charset=utf-8`, `text/plain`, `image/png`, `image/*`, `text/uri-list`, custom app types), request a bounded set of types (often just the single highest-preference type per entry, or a few), store each as its own blob keyed by MIME, and when restoring re-offer exactly the stored MIME types. Do not request every offered MIME blindly: a source can advertise many types and each `receive` is a full transfer.
- `x-kde-passwordManagerHint` should be inspected from the offer MIME list without downloading it unless you need its value; if you do request it, remember it is a separate small stream (wl-copy serves `secret`/`public`).

### 4. Hyprland's own clipboard behavior

- Implemented globals/versions in Hyprland 0.57.0 (`ProtocolManager.cpp`): `wl_seat` v9 (`:174`), core `wl_data_device_manager` v3 (`:175`), `zwlr_data_control_manager_v1` v2 (`:213`), `zwp_primary_selection_device_manager_v1` v1 (`:214`), `ext_data_control_manager_v1` v1 (`:230`). Hyprland's core data device implementation supports the focus-scoped selection delivery described above.
- Hyprland has no built-in clipboard history or clipboard-persistence manager in the inspected tree: a search for clipboard-related code finds XWayland clipboard bridging (`src/xwayland/XWM.cpp`, `XDataSource.cpp`), data device protocols, and the seat selection state; the wiki directs users to external managers (`cliphist`, `clipman`, `clipvault`, `clipse`, `copyq`, `wl-clip-persist`, `cursor-clip`). There is no mime-type history store in `SeatManager` or `ProtocolManager`.
- Source lifetime: `CSeatManager::setCurrentSelection` listens to `source->m_events.destroy` and calls `setCurrentSelection(nullptr)` when the source disappears (`SeatManager.cpp:738-755`); `setCurrentPrimarySelection` does the same (`:767-784`). Therefore a Wayland client's clipboard data is gone once that client destroys its source/exits; Hyprland does not cache bytes. Issue #9638 confirms this is treated as expected Wayland behavior (`https://github.com/hyprwm/Hyprland/issues/9638`, closed 2025-03-16).
- Hyprland's data-control protocol code is duplicated for wlr and ext: `src/protocols/DataDeviceWlr.{hpp,cpp}` and `src/protocols/ExtDataDevice.{hpp,cpp}`. Offers are created on selection updates with `m_source` pointing at the `IDataSource`; `receive` calls `m_source->send(mime, fd)` (`DataDeviceWlr.cpp:14-29`; `ExtDataDevice.cpp:14-29`); sources send `send`/`cancelled` through the generated protocol resource (`DataDeviceWlr.cpp:80-98`; `ExtDataDevice.cpp:80-98`). `finished` on seat/device teardown is not visibly sent by Hyprland's destroyResource methods; a daemon should tolerate device resources becoming inert or the Wayland connection closing (implementation observation; wlroots sends `finished` in `wlr_ext_data_control_device_v1_destroy`, `wlroots/types/wlr_ext_data_control_v1.c:529-534`).
- Hyprland protocol leniencies to know: data-control `set_selection`/`set_primary_selection` logs a warning for reused sources but still accepts them (`DataDeviceWlr.cpp:121-127`, `:138-144`; `ExtDataDevice.cpp:121-127`, `:138-144`); `source.offer` handler just appends MIME types without enforcing `invalid_offer` after selection (`DataDeviceWlr.cpp:60`; `ExtDataDevice.cpp:60`); wlroots does enforce both (`wlroots/types/wlr_ext_data_control_v1.c:39-44`, `:353-361`). A portable daemon must follow the XML, not Hyprland's permissiveness.
- Hyprland's data-control primary handlers do not check `misc:middle_click_paste` (`DataDeviceWlr.cpp:130-145`; `ExtDataDevice.cpp:130-145`), while standalone primary selection does (`PrimarySelection.cpp:114-121`); config default is true (`ConfigValues.cpp:612`).
- XWayland bridge: Hyprland's XWM proxies X11 CLIPBOARD/PRIMARY to/from Wayland selection sources (`src/xwayland/XWM.cpp:1360-1374`; `XWM.cpp:742-867`) and checks XWayland keyboard focus before allowing X11 selection access (`XWM.cpp:776-780`). This is separate from Wayland data-control; XWayland clipboard sync issues have been reported historically (#6247, #8338, #6132; e.g. #6247 closed after fixes in 2024). Do not treat old issue threads as current behavior; primary source is current `XWM.cpp`.

### 5. Direct Wayland wire protocol in Blood vs libwayland FFI

#### 5.1 Wire framing (what a no-libwayland implementation must build)

- Transport: AF_UNIX SOCK_STREAM connected to `$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY` (or absolute path, or inherited fd via `WAYLAND_SOCKET`) (`Protocol.md:60-68`; `wayland/src/wayland-client.c:1158-1224`). Messages are 32-bit words in **host byte order**; header is 2 words: word 0 = sender object ID (32-bit), word 1 = `(message_size_bytes << 16) | opcode` where size includes the 8-byte header (minimum 8) and opcode is 16-bit (`Protocol.md:70-77`; serialization in `wayland/src/connection.c:1416-1421`).
- Arguments are 32-bit aligned, typed implicitly from XML: `int`/`uint` 32-bit; `fixed` signed 24.8; `string` = uint32 length including NUL + UTF-8 bytes + NUL padded to 32 bits; `object`/`new_id` = 32-bit ID (0 null); `array` = uint32 byte length + bytes padded; `fd` is **not** in the byte buffer but in `SCM_RIGHTS` ancillary data on the Unix socket (`Protocol.md:79-117`). The protocol does not specify exactly where ancillary data appears; fd order matches fd arguments across messages, and any byte (even header) may carry fds, so implementations must queue incoming bytes/fds until whole messages are available (`Protocol.md:119-128`; libwayland does this with fd ring buffers, `connection.c:392-440`, `:518-567`, `:1411-1413`). Sending fds uses `sendmsg` with `SCM_RIGHTS` (and libwayland has special handling to send at least one data byte with ancillary data, `connection.c:461-495`; `build_cmsg` at `:392-407`). Handle `EAGAIN`, nonblocking socket, `MSG_NOSIGNAL`, close fds on overflow (`connection.c:414-440`, `:493-501`).
- Object model: IDs are unique per client; client IDs range `[2, 0xfeffffff]`, server IDs `[0xff000000, 0xffffffff]`; 0 is null; 1 is `wl_display`; IDs must be densely packed (ID N not used before N-1) and libwayland enforces this (`Protocol.md:186-197`). Server events for destroyed objects are acknowledged with `wl_display.delete_id(id)` to let the client reuse IDs (`wayland.xml:101-114`); implement an object table and handle `wl_display.error` (`wayland.xml:71-99`). Requests/events get opcodes by order of declaration in XML; adding messages only at the end preserves compatibility (`wayland/doc/book/src/Message_XML.md:176-179`).
- Minimal message sequence for this daemon: `wl_display.get_registry(new_id wl_registry)` (request opcode 1 on `wl_display`, signature `n`); receive `wl_registry.global(name, interface:string, version)` events (opcode 0) and `global_remove` (opcode 1) (`wayland.xml:55-69`, `:117-178`); `wl_registry.bind(name, interface_string, version, new_id)` on the wire. Note the XML declares `bind` with only `name` and `id` (`wayland.xml:141-148`) because `id` is a `new_id` **without** an interface attribute; the spec says such a `new_id` implicitly adds a `string` interface name and `uint` version before the new ID (`Message_XML.md:348-361`; scanner emits these args at `wayland/src/scanner.c:1320-1346`). So the wire payload is `name:uint, interface:string, version:uint, id:new_id`; the generated libwayland `wl_registry_bind(registry, name, interface, version)` passes `interface->name, version` explicitly (`wayland/tests/data/example-client.h:1141-1149`).
- Roundtrip: `wl_display.sync(new_id wl_callback)` then wait for `wl_callback.done` (object 1 request 0; `wayland.xml:37-53`, `:180-195`); libwayland implements `wl_display_roundtrip` this way (`wayland-client.c:1465-1517`). To use data-control you need only `wl_display`, `wl_registry`, `wl_seat` (bind version >= 2 to read `name`), `wl_callback`, and the data-control manager/device/source/offer objects; no surface/compositor/shm needed. Bind globals with version = `min(server_version, client_max)`; request/event `since` rules mean binding lower versions must not use newer opcodes (`Message_XML.md:132-154`, `:212-229`). If you bind ext-data-control v1, all primary-selection requests/events are valid; if you bind wlr v1, do not send/expect primary-selection messages (`wlr-data-control-unstable-v1.xml:147-188`).

#### 5.2 Is raw wire in Blood realistic?

- Blood 0.0.19 supports C FFI: `extern service` bindings, `Ffi { symbols: [...] }`, `@repr(C)` structs/unions/enums, `@export`/`@c_fn`, and linking C sources/static or shared libs via `Ffi` `Link { c_sources, libs, ... }` (`blood guide ffi`, local CLI, 2026-12-23). Its documented std surface (`blood guide std`) exposes files/stdio/env/bytes/collections/concurrency but no AF_UNIX socket, `sendmsg`/`recvmsg`, `SCM_RIGHTS`, or `poll` APIs, so even a "raw" implementation needs FFI for the transport syscalls and event loop.
- Option A (recommended): FFI to `libwayland-client` and use wayland-scanner-generated protocol code. Link `wayland-client` through `Ffi` and compile generated client headers/code (`wayland-scanner client-header` + `private-code`/`code`; `wl-clipboard/meson.build` uses exactly `client-header` and `private-code`/`code`). You can either wrap generated inline functions in a tiny C shim (best: listeners and lifecycle live in C, callbacks call exported Blood functions) or bind the `wl_proxy_marshal_flags`/`wl_proxy_add_listener` C ABI directly (`wayland-client-core.h:133-143`, `:191`). libwayland then handles socket path/WAYLAND_SOCKET, fd queuing, `delete_id`, major/minor version rules, dispatch, flush, roundtrip, and thread-safe read-prepare (`wayland-client-core.h:240-317`; `wayland-client.c:1465-1517`). Blood's callback records (`@c_fn`, `allow_callbacks`) make a C shim for `wl_*_listener` structs the pragmatic boundary; avoid trying to store Blood closures in C listener fields.
- Option B (viable, more work): write the wire codec/objects/state machine in Blood and use a small C/FFI shim only for `socket/connect/sendmsg/recvmsg/poll` and `SCM_RIGHTS` (or handle syscalls via libc FFI). This is realistic for the narrow message set above (~a dozen interfaces/messages) if you implement: fd queue, 32-bit aligned encoder/decoder, object ID allocation/delete_id, event dispatch loop, flush/read, error handling. It is a meaningful protocol-library project, not merely a parser; risk is subtle ancillary-fd timing and object lifetime bugs. The protocol is fully documented in the Wayland book and XML, so it is not blocked on missing specs (`Protocol.md:60-128`; `Message_XML.md`). A middle ground is C shim for transport + fd passing, Blood for framing/objects/state.
- Recommendation: ship v1 with Option A (libwayland-client + wayland-scanner C, thin C shim for listener glue, Blood daemon logic). Target `ext_data_control_manager_v1` v1 and fall back to `zwlr_data_control_manager_v1` v2. Revisit raw wire only if eliminating the libwayland/C dependency is a hard requirement; either way, keep clipboard state machine and storage in Blood.

### 6. Concrete daemon pseudo-architecture and state machine

```text
Types:
  SeatKey = seat global name / id
  Kind = Regular | Primary
  Offer { id, seat, kind, mimes: Vec<str>, dead: bool }
  PendingOffer { mimes: Vec<str> } // populated by offer events, keyed by new_id
  Capture {
    offer_id, seat, kind, mime,
    read_fd, read_buf/partial spool file,
    bytes_read, started_at, stale: bool
  }
  Entry {
    id/hash, seat, kind,
    blobs: Map<mime, SpoolFile>,   // content-addressed files on disk
    total_bytes, created_at,
    sensitive_hint: Option<"secret"|"public"|unknown>,
    source_was_primary: bool
  }
  OwnedSource { resource/source_id, seat, kind, entry_id, active: bool }
  State:
    current_offer[seat][kind]: Option<Offer>
    captures: Map<offer_id+mime, Capture>
    owned_source[seat][kind]: Option<OwnedSource>
    self_restore_expected: bool / set of pending restore markers
    history: store (SQLite/files)
    policy: mime_allowlist/preference, max_bytes_per_offer, max_types, notify_debounce,
            persist_enabled, restore_on_source_exit, store_primary, skip_sensitive_persist

Startup:
  1. connect $XDG_RUNTIME_DIR/$WAYLAND_DISPLAY (or WAYLAND_SOCKET); handle failure clearly.
  2. wl_display.get_registry -> wl_display.sync roundtrip; collect globals.
  3. bind wl_seat (version >= 2 if seat-name matching needed).
  4. if global ext_data_control_manager_v1: bind v1 -> manager = EXT
     else if global zwlr_data_control_manager_v1: bind min(version,2) -> manager = WLR
     else: error "no data-control protocol; cannot watch clipboard without focus".
  5. for each configured seat (or all seats/default):
       manager.get_data_device(new_id, seat)
       register device listeners: data_offer, selection, primary_selection, finished
  6. roundtrip barrier; initial selection/primary_selection events populate snapshot.
     For each initial offer: capture asynchronously (do not wait/poll).
  7. enter event loop: poll(wl_display fd, capture read fds, maybe source write fds/timers).
     Use wl_display_prepare_read/read_events/dispatch_pending/flush if libwayland.

Wayland event handlers:
  on_registry_global(name, iface, ver):
    if manager not chosen and iface == ext/wlr manager: bind (prefer ext).
    if iface == wl_seat: record seat; get_data_device if manager ready.
  on_registry_global_remove(name): if seat removed: cancel its captures, drop state.
  on_data_offer(offer_id):
    pending[offer_id] = PendingOffer{mimes: []}; // no capture yet
  on_offer_mime(offer_id, mime):
    if pending has offer_id: pending[offer_id].mimes.push(mime)
  on_selection(kind, offer_id_or_null):
    old = current_offer[seat][kind]
    // Protocol ordering guarantees all offer events arrived before selection.
    if old != null:
       old.dead = true
       cancel_or_mark_stale_captures(old)
       if old is still active resource: offer.destroy(old)
    if offer_id == null:
       current_offer[seat][kind] = None
       destroy owned_source? (no; keep for restore if desired)
       if kind == Regular and policy.restore_on_source_exit:
          if owned_source[seat][kind] == null and last_entry exists:
             restore(seat, kind, last_entry)
       notify_state(empty) // coalesce with debounce if UI/history
       return
    offer = take pending[offer_id], mark active
    current_offer[seat][kind] = offer
    // Destroy owned source if someone else now owns selection? Compositor already
    // cancelled it; source.cancelled handler will clean up. Set owned_source = None
    // when selection is external (or wait for cancelled).
    if is_self_restore_offer(offer): return   // avoid echo/capture loop
    schedule_capture(offer)  // immediate, no debounce delay

Capture (per offer, per selected MIME; async):
  choose mimes = filter(offer.mimes, policy)  // e.g. first matching preference or all allowed
  detect sensitive_hint = offer.mimes.contains("x-kde-passwordManagerHint")
  for mime in chosen (bounded count):
     if offer.dead or current_offer changed: break
     pipe2(O_CLOEXEC|O_NONBLOCK) -> (r, w)
     offer.receive(mime, w)
     flush display        // ensure request is sent before waiting
     close(w)             // receiver copy; source will write and close its end
     register r in event loop with Capture{stale:false,...}
  // Never waitpid, sleep, or blocking-read here.

Capture fd readable:
  n = read(fd, buf) nonblocking
  if n > 0:
     if capture.stale: discard; close; return
     append to spool file / memory; if bytes > max_bytes:
        mark capture failed/truncated; close read fd; remove partial; return
  if n == 0 (EOF):
     close(fd); remove capture
     if !capture.stale and offer still current:
        commit blob for mime; when all requested mimes done (or at least preferred):
           if complete entry valid: store entry (history), update last_entry
           if sensitive_hint: record metadata, apply policy (skip history/redact)
           notify(entry) // debounce UI/IPC notifications here, not capture
  if n < 0 and EAGAIN: keep registered
  if n < 0 other (EPIPE/EIO...): close; if !stale discard partial; cleanup

Invalidation/races:
  on selection change / NULL:
    mark all captures for old offer stale; keep fds registered and drain until EOF or close
    immediately? Closing read end is OK to abort; if draining, cap bytes; never commit.
  source dies before read:
    compositor emits NULL selection (or old offer becomes inert); receive on stale offer
    closes fd (wlroots) or Hyprland marks offer dead and closes fd; reader gets EOF/0 bytes.
    Because selection changed, stale flag means no commit. Also mark last_entry invalidated
    if policy is restore-on-exit and selection became NULL.
  offer receive fails / no data: store failure metadata; no partial entry.
  ignore late events for destroyed offer ids.

Restore / own selection:
  restore(seat, kind, entry):
    src = manager.create_data_source(new_id)
    for (mime, blob) in entry.blobs: src.offer(mime)
    if entry.sensitive_hint present: src.offer("x-kde-passwordManagerHint")
    // (all offer() before set_selection; fresh source per restore)
    if kind == Regular: device.set_selection(src)
    else: device.set_primary_selection(src)
    owned_source[seat][kind] = OwnedSource{id, entry, active}
    self_restore_expected = true  // next selection event for this kind is ours
    flush display

  source.send(mime, fd):
    // compositor gave us fd; serve asynchronously / carefully, not blocking event loop
    look up blob for (owned_source, mime)
      if mime == "x-kde-passwordManagerHint": write entry.sensitive_hint or "public"/"secret"
      else stream blob bytes to fd (write loop handling EAGAIN/EPIPE; ignore SIGPIPE globally)
    close(fd) when done; if write error, log; never crash daemon
  source.cancelled:
    owned_source.active = false; destroy source proxy; don't clear history
    self_restore_expected = false
  selection event after own set_selection:
    if self_restore_expected: consume/ignore (clear flag); do not recapture
    else external change: normal capture path
  selection NULL after source exit:
    if owned_source exists: source was replaced/cancelled; clear owned_source on cancelled
    if policy.restore_on_source_exit and last_entry valid:
       restore(...)  // keeps clipboard alive after source app quits
    else notify empty
  user/history pick:
    restore(seat, Regular, selected_entry) // replaces current selection; old app gets cancelled
    update last_entry accordingly (avoid dupes via content hash)

Policy/UX:
  - Capture immediately on selection; debounce only history/UI notifications and duplicate
    content-hash coalescing (never delay capture: source may exit or be replaced).
  - MIME filter/preference per config; cap #types captured per offer, bytes, duration.
  - Store blobs on disk/temp content-addressed; keep small text inline; evict by quota/age.
  - Primary selection: separate kind/state; default do not persist/restore primary
    (Hyprland wiki warns wl-clip-persist primary can cause GTK side effects).
  - Sensitive: if x-kde-passwordManagerHint present, do not persist to disk by default;
    notify consumers with sensitive flag; wl-paste sets CLIPBOARD_STATE=sensitive when
    this pseudo-MIME is present.
  - Handle device.finished/global_remove/disconnect: mark all captures stale, cancel
    owned sources, reconnect with backoff; keep persisted history.
```

### Evidence quick index (file:line and URLs)

- Protocol XMLs:
  - `wayland/protocol/wayland.xml` (commit `f2ecaa6`, v1.26.90, 2026-10-27): https://gitlab.freedesktop.org/wayland/wayland/-/blob/f2ecaa61a3a82944ae069de5413104ab7ba2109f/protocol/wayland.xml
  - `wayland-protocols/staging/ext-data-control/ext-data-control-v1.xml` (commit `18c75ca`, v1.50, 2026-12-10): https://gitlab.freedesktop.org/wayland/wayland-protocols/-/blob/18c75ca1ac8eb1aaa5f9ef0bb0ceaf01bf4fec95/staging/ext-data-control/ext-data-control-v1.xml
  - `wayland-protocols/unstable/primary-selection/primary-selection-unstable-v1.xml` (same commit): https://gitlab.freedesktop.org/wayland/wayland-protocols/-/blob/18c75ca1ac8eb1aaa5f9ef0bb0ceaf01bf4fec95/unstable/primary-selection/primary-selection-unstable-v1.xml
  - `wlr-protocols/unstable/wlr-data-control-unstable-v1.xml` (commit `1106a4a`, 2026-10-16): https://gitlab.freedesktop.org/wlroots/wlr-protocols/-/blob/1106a4a1c57562ddd438c547da4c0d6dc150d624/unstable/wlr-data-control-unstable-v1.xml
- Wayland docs/source (commit `f2ecaa6`, v1.26.90):
  - `doc/book/src/Protocol.md` (architecture, wire format, object IDs): https://gitlab.freedesktop.org/wayland/wayland/-/blob/f2ecaa61a3a82944ae069de5413104ab7ba2109f/doc/book/src/Protocol.md
  - `doc/book/src/Message_XML.md` (opcode order, new_id implicit interface/version, versioning): https://gitlab.freedesktop.org/wayland/wayland/-/blob/f2ecaa61a3a82944ae069de5413104ab7ba2109f/doc/book/src/Message_XML.md
  - `src/connection.c` (wire serialization, SCM_RIGHTS, fd/read queues): https://gitlab.freedesktop.org/wayland/wayland/-/blob/f2ecaa61a3a82944ae069de5413104ab7ba2109f/src/connection.c
  - `src/wayland-client.c`, `src/wayland-client-core.h`, `src/scanner.c`.
- wl-clipboard (commit `5ec4f89`, v2.3.0, 2026-09-15; latest tag v2.3.0 `67a7b93`):
  - `src/types/registry.c`, `src/types/device.c`, `src/types/offer.c`, `src/types/source.c`, `src/types/copy-action.c`, `src/wl-paste.c`, `src/wl-copy.c`, `src/util/misc.c`, `src/util/string.c`, `src/includes/selection-protocols.h`, `data/wl-clipboard.1`, `meson.build`: https://github.com/bugaevc/wl-clipboard/tree/5ec4f89937614abe70f49f93c79b0d97716487fd
- Hyprland (commit `34a0222`, v0.57.0, 2026-12-22): https://github.com/hyprwm/Hyprland/tree/34a022239b08a9b62b02cf1edba0ade660db2e10
  - `src/protocols/ProtocolManager.cpp:174-175`, `:213-214`, `:230`
  - `src/protocols/DataDeviceWlr.cpp`, `src/protocols/ExtDataDevice.cpp`, `src/protocols/core/DataDevice.cpp`, `src/protocols/PrimarySelection.cpp`
  - `src/seat/SeatManager.cpp:732-788`, `src/config/values/ConfigValues.cpp:612`
  - `src/xwayland/XWM.cpp:742-867`, `:1360-1374`; `CMakeLists.txt:575`, `:623`; `protocols/wlr-data-control-unstable-v1.xml:44`
  - PR #11323 (merged 2025-08-15, merge `aaedce5`): https://github.com/hyprwm/Hyprland/pull/11323
  - Issue #9638 (closed 2025-03-16): https://github.com/hyprwm/Hyprland/issues/9638
  - Hyprland Wiki clipboard managers (last updated 2026-08-29): https://wiki.hypr.land/0.57.0/useful-utilities/clipboard-managers/
- wlroots (commit `fb74a50`, v0.21.0-dev, 2026-12-23):
  - `types/wlr_ext_data_control_v1.c`, `include/wlr/types/wlr_ext_data_control_v1.h`, `include/wlr/types/wlr_data_control_v1.h`: https://gitlab.freedesktop.org/wlroots/wlroots/-/tree/fb74a500fe0b0fb1b66847f4e0da7cec9e23c536
- Sway (commit `c7aa14e`, v1.13-dev, 2026-12-20): `sway/server.c:535-544`: https://github.com/swaywm/sway/blob/c7aa14ea3c1f62ab715a0ec9af8406f3e3a8e03b/sway/server.c
- Blood 0.0.19 (`blood --version` #5e13f0cd, 2026-12-23): `blood guide ffi`, `blood guide std` (local CLI; no socket/SCM_RIGHTS/poll in std card; FFI/`Ffi Link` available).
- Secondary (explicitly not source-of-truth): Lamco DSI ext-data-control-v1 page (`https://lamco.ai/products/lamco-dsi-tools/interfaces/ext-data-control-v1/`, capture 2026-11-27/28); wayfolio protocol listing (`https://wayfolio.github.io/p/ext_data_control_v1.html`).

## Conflicts

- wl-clipboard man page says `--watch` "requires a compositor that supports the wlroots data-control protocol" (`data/wl-clipboard.1:97`), and BUGS refers to "the wlroots data-control protocol" (`:177-184`), but the code accepts either `ext_data_control_manager_v1` or `zwlr_data_control_manager_v1` (`src/util/misc.c:51-63`; `src/wl-paste.c:537-540`) and prefers ext-data-control over wlr (`src/types/registry.c:156-172`). The code is authoritative for current behavior; the man text is outdated/generic.
- wl-clipboard's primary-selection comment says "We also prefer wlr-data-control" (`src/types/registry.c:174-181`), but the code immediately tries `ext_data_control_manager_v1` before wlr (`:188-199`). Follow the code (ext preferred).
- Hyprland vs protocol/wlroots: Hyprland logs a warning and accepts reused data-control sources (`DataDeviceWlr.cpp:121-127`, `:138-144`; `ExtDataDevice.cpp:121-127`, `:138-144`) and appends MIME offers after selection (`:60`), whereas the XML requires `used_source`/`invalid_offer` errors (`ext-data-control-v1.xml:83-90`, `:194-209`) and wlroots enforces them (`wlroots/types/wlr_ext_data_control_v1.c:39-44`, `:353-361`). A portable daemon must obey the XML.
- Core protocol spec requires a serial for `set_selection` (`wayland.xml:971-984`; primary XML `:100-110`), but Hyprland's handlers ignore the serial argument (`DataDevice.cpp:304-318`; `PrimarySelection.cpp:114-137`). Expected behavior across compositors should assume serial/focus validation; do not rely on Hyprland's permissiveness.
- Hyprland gates standalone `zwp_primary_selection_device_manager_v1` on `misc:middle_click_paste` (`PrimarySelection.cpp:114-121`), but its data-control primary handlers do not apply that gate (`DataDeviceWlr.cpp:130-145`; `ExtDataDevice.cpp:130-145`). Whether intentional is not documented in the inspected files; flag for follow-up.
- Ext-data-control is staged/testing (`ext-data-control-v1.xml:35-38`) while wlr-data-control is deprecated (`wlr-data-control-unstable-v1.xml:43-44`; wlroots header `:15-20`). Target ext first, keep wlr fallback; exact long-term staging graduation timeline is not established by source.

## Not found

- No protocol-level sensitive/secret or explicit-clear hint in the core/data-control/primary XMLs inspected; only the `x-kde-passwordManagerHint` pseudo-MIME convention in wl-clipboard. wl-clipboard man explicitly confirms existing protocols do not let it identify `clear`/`sensitive` without that MIME (`wl-clipboard/data/wl-clipboard.1:152-160`). Checked: `wayland.xml`, `ext-data-control-v1.xml`, `wlr-data-control-unstable-v1.xml`, `primary-selection-unstable-v1.xml`.
- No protocol-level size limit, length prefix, resume/incremental API, or total-size negotiation in data-control/primary XML; transfer is one fd stream read until EOF (`ext-data-control-v1.xml:244-260`; `wlr-data-control-unstable-v1.xml:249-265`; `primary-selection-unstable-v1.xml:154-168`). Checked those XMLs; no other mechanism found.
- No protocol mechanism in data-control offers to identify the source client/application (no app_id/pid fields); checked `ext-data-control-v1.xml` and `wlr-data-control-unstable-v1.xml` interface definitions. Self-echo must be handled by daemon-side state/content matching.
- Exhaustive primary-source implementation status for every compositor (KWin, Mutter, COSMIC, labwc, etc.) was not verified; only Hyprland, wlroots, and Sway master were checked in source. Secondary pages disagree by version (e.g., Sway 1.9 vs 1.11) and are labeled secondary above.
- No built-in clipboard history/persistence manager found in Hyprland source; searched for clipboard/data-control usage in `src/` and checked `SeatManager.cpp`, `ProtocolManager.cpp`, `XWM.cpp`. Hyprland wiki points to external tools.
- Did not find dedicated Blood `std` APIs for AF_UNIX sockets, `sendmsg`/`recvmsg`, `SCM_RIGHTS`, or `poll` in `blood guide std` (Blood 0.0.19); FFI is documented via `blood guide ffi`, and no Blood project exists in this repo to test a concrete implementation.
- No official timeline or acceptance criteria for ext-data-control leaving staging was found in `wayland-protocols/staging/ext-data-control/README` (only maintainer name) or XML beyond the testing-phase warning (`ext-data-control-v1.xml:35-38`).

## References

- Wayland core protocol XML, `wayland` commit `f2ecaa61a3a82944ae069de5413104ab7ba2109f` (v1.26.90, 2026-10-27): https://gitlab.freedesktop.org/wayland/wayland/-/blob/f2ecaa61a3a82944ae069de5413104ab7ba2109f/protocol/wayland.xml
- Wayland protocol book, `Protocol.md` and `Message_XML.md` at same commit: https://gitlab.freedesktop.org/wayland/wayland/-/blob/f2ecaa61a3a82944ae069de5413104ab7ba2109f/doc/book/src/Protocol.md , https://gitlab.freedesktop.org/wayland/wayland/-/blob/f2ecaa61a3a82944ae069de5413104ab7ba2109f/doc/book/src/Message_XML.md
- wayland-protocols `ext-data-control-v1.xml` and `primary-selection-unstable-v1.xml`, commit `18c75ca1ac8eb1aaa5f9ef0bb0ceaf01bf4fec95` (v1.50, 2026-12-10): https://gitlab.freedesktop.org/wayland/wayland-protocols/-/blob/18c75ca1ac8eb1aaa5f9ef0bb0ceaf01bf4fec95/staging/ext-data-control/ext-data-control-v1.xml , https://gitlab.freedesktop.org/wayland/wayland-protocols/-/blob/18c75ca1ac8eb1aaa5f9ef0bb0ceaf01bf4fec95/unstable/primary-selection/primary-selection-unstable-v1.xml
- wlr-protocols `wlr-data-control-unstable-v1.xml`, commit `1106a4a1c57562ddd438c547da4c0d6dc150d624` (2026-10-16): https://gitlab.freedesktop.org/wlroots/wlr-protocols/-/blob/1106a4a1c57562ddd438c547da4c0d6dc150d624/unstable/wlr-data-control-unstable-v1.xml
- wl-clipboard source and man page, commit `5ec4f89937614abe70f49f93c79b0d97716487fd` (v2.3.0, 2026-09-15): https://github.com/bugaevc/wl-clipboard/tree/5ec4f89937614abe70f49f93c79b0d97716487fd
- Hyprland source, commit `34a022239b08a9b62b02cf1edba0ade660db2e10` (v0.57.0, 2026-12-22): https://github.com/hyprwm/Hyprland/tree/34a022239b08a9b62b02cf1edba0ade660db2e10
- Hyprland PR #11323 (ext-data-control, merged 2025-08-15): https://github.com/hyprwm/Hyprland/pull/11323
- Hyprland issue #9638 (clipboard erased on client close, closed 2025-03-16): https://github.com/hyprwm/Hyprland/issues/9638
- Hyprland Wiki "Clipboard managers" (v0.57.0, last updated 2026-08-29): https://wiki.hypr.land/0.57.0/useful-utilities/clipboard-managers/
- wlroots source, commit `fb74a500fe0b0fb1b66847f4e0da7cec9e23c536` (0.21.0-dev, 2026-12-23): https://gitlab.freedesktop.org/wlroots/wlroots/-/tree/fb74a500fe0b0fb1b66847f4e0da7cec9e23c536
- Sway `sway/server.c`, commit `c7aa14ea3c1f62ab715a0ec9af8406f3e3a8e03b` (1.13-dev, 2026-12-20): https://github.com/swaywm/sway/blob/c7aa14ea3c1f62ab715a0ec9af8406f3e3a8e03b/sway/server.c
- Blood CLI docs, 0.0.19: `blood guide ffi`, `blood guide std` (local, 2026-12-23).
- Secondary comparison matrix (not source-of-truth): https://lamco.ai/products/lamco-dsi-tools/interfaces/ext-data-control-v1/ ; https://wayfolio.github.io/p/ext_data_control_v1.html
