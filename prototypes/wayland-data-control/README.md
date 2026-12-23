# Throwaway prototype: C/FFI Wayland data-control shim

This branch answers PROCH-6 only. It is not the Procheiro v1 implementation and is
not a source of truth. Delete the branch after the owner's reaction.

## Question

Does a thin C/FFI shim using `libwayland-client` and wayland-scanner-generated
`ext-data-control-v1` (with `wlr-data-control-unstable-v1` v2 fallback) work on
Hyprland 0.57.2 to bind per-seat devices, capture bounded text/URL/image offers,
restore through a fresh source, and suppress self-echo, and what breaks?

## Layout

- `shim.c`, `shim.h`: C shim owning the Wayland protocol proxies and listeners.
  It exposes a small event queue and request functions to Blood, plus nonblocking
  fd read/write/now helpers. No Blood callbacks are stored in C listener structs.
- `main.blood`, `package.blood`: Blood state machine and CLI (`capture`, `restore`).
  Blood owns offer MIME collection, sensitivity skip, bounded capture, fresh-source
  offer/commit, self-echo suppression, and source-send payload serving.
- `protocols/`, `*-protocol.c`, `*-client-protocol.h`: copied XML and unmodified
  `wayland-scanner` 1.26.0 output for `ext-data-control-v1` and
  `wlr-data-control-unstable-v1` v2.
- `run.sh`: one-command headless Sway scenario runner.

## Run

```sh
./run.sh
```

Or build and run against the live session:

```sh
blood --db /tmp/proch6-db build prototype.main -o /tmp/proch6-wlshim
/tmp/proch6-wlshim capture --protocol auto --duration-ms 1000 --max-bytes 4096
/tmp/proch6-wlshim restore --protocol ext --mime text/plain\;charset=utf-8 --text 'hello' --duration-ms 1000
```

`capture` is read-only. `restore` takes the selection while its source is alive
and leaves it cleared when the process exits; use a headless compositor for
repeatable read/write tests so a live clipboard manager is not disturbed.

## What worked

On Hyprland 0.57.2 (`WAYLAND_DISPLAY=wayland-1`) against the live single-seat session:

- `ext-data-control-v1` was preferred and `wlr-data-control-unstable-v1` v2 was
  available and worked when forced with `--protocol wlr`.
- One `wl_seat` (`Hyprland`) was bound; its data-control device delivered the
  initial selection snapshot during the connect roundtrip.
- Read-only capture read the live `text/plain;charset=utf-8` selection (32 bytes).
- A fresh source restored text with the existing Omarchy watcher running; the
  selection event broadcast back to the same data-control device was suppressed
  as self-echo on both ext and wlr. The source served the watcher's send requests.
- The live clipboard was restored to its original text with `wl-copy` afterward.

On a headless Sway 1.12 / wlroots 0.20 compositor (`ext` and forced `wlr` paths):

- Cross-process restore + capture worked for `text/plain;charset=utf-8`,
  `text/uri-list`, and `image/png` (67-byte PNG; first 8 bytes kept as `89,80,78,71,13,10,26,10`).
- An offer with `x-kde-passwordManagerHint` was skipped without reading payload.
- A 100-byte text offer against `--max-bytes 32` failed with `error=cap_exceeded`
  and captured nothing.
- A second source replacing the first delivered `source cancelled` to the first.
- Both protocols bound one device per seat, sent offers before selection, refused
  source reuse in the shim, and served fresh-source `send` events.

## What broke or needs care

- **Initial snapshot vs self-echo:** the first selection/NULL event is queued
  during connect. Arming the self-echo expectation before draining that snapshot
  consumed the stale NULL event as the echo, then recaptured the daemon's own
  selection; because the capture read blocked the event loop that serves
  `source.send`, the same process deadlocked until timeout. The prototype now
  drains initial events before commit; the daemon must also keep capture
  asynchronous with event dispatch.
- **Single pending-echo flag is racy:** self-echo has no protocol source identity.
  A single expected-restore flag works in these tests, but a concurrent external
  writer between `set_selection` flush and the echo event could make it suppress
  the wrong selection. The settle phase needs stronger matching or serialized
  ownership handling.
- **Capture must not block source sends:** a synchronous bounded read loop that
  only polls the Wayland fd without serving `source.send` stalls when the same
  process owns the source. Production capture belongs in the main poll loop with
  read fds, deadlines, and stale-offer invalidation; this prototype still commits
  a read that started before a selection change if the change is processed later.
- **Multiple send requests are normal:** one watcher caused three `send` events
  (text, hint, text) for a single selection. The daemon must serve every request
  asynchronously and close each fd; `SIGPIPE` must be ignored. The prototype wrote
  the same payload to `x-kde-passwordManagerHint` (real code should answer that
  pseudo-MIME with the hint value, not clipboard bytes).
- **Primary selection events always arrive:** initial `primary_selection` with
  NULL and later primary offers were delivered; the prototype ignores primary,
  matching the default-off choice. Any implementation must still destroy those
  offers.
- **FFI shape:** `libwayland-client` plus generated protocol C compiled through
  Blood `Ffi { linux: Link { c_sources, libs: ["wayland-client"] } }` worked. The
  event queue + accessor functions avoided C-to-Blood callbacks and closures.
  Blood needs a small C helper for nonblocking fd reads (to distinguish EAGAIN
  from EOF) and bounded writes; raw fds cross as `i32`.
- **Not exercised:** multiple concurrent seats, seat/global hotplug (`finished`),
  compositor disconnect/reconnect, stale in-flight capture invalidation,
  oversized multi-megabyte image streams, or a non-Hyprland compositor's strict
  `used_source` error. The code obeys the XML (fresh source per restore, all
  `offer` before `set_selection`) but those paths remain unproven by this run.
- **Live test scope on Hyprland:** text capture was read-only; restore/self-echo
  used a sensitive-hint payload so the host watcher would not persist it. URL and
  image capture plus source-send payload serving were verified on headless Sway,
  not with a live non-sensitive Hyprland selection.

## Verdict for the owner

The C/FFI boundary and both protocol paths are viable on Hyprland 0.57.2; the
risky parts are the capture/self-echo state machine and event-loop integration,
not libwayland-client or the generated protocols.
