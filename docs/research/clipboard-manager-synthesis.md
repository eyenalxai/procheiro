# Clipboard manager in Blood for Linux / Wayland / Hyprland — research synthesis

> **Do not use as source of truth.** Exploratory research findings only. Verify every claim against current code, pinned source, or primary documentation before relying on it.

Date: 2026-12-23
Status: answered (with labelled proposals, resolved conflicts, and open gaps)
Scope: Linux x86-64/arm64, Wayland, Hyprland 0.57.2, Omarchy 4.6.2, Blood v0.0.19 (`c6c40ac`). Raw track dumps are `w1`–`w9` in this directory; this file is the verified synthesis.

## Answer

Build a **single-owner daemon + fast native picker + CLI** in Blood:

- `procheiro-daemon` owns the Wayland data-control connection (capture + restore/persistence), storage, in-memory search index, and a Unix-socket IPC API.
- `procheiro-picker` is a `pkg/ui` layer-shell overlay picker (720×480 card, search + filter chips + virtualized list + preview pane).
- A thin **C/FFI Wayland shim** (wayland-scanner generated `ext-data-control-v1` with `wlr-data-control-unstable-v1` v2 fallback, linked against `libwayland-client`) is the one unavoidable native seam; the state machine, storage, search, and UI stay in Blood.
- Storage: pure-Blood SQLite (`pkg/sql/sqlite` over `pkg/bsqlite`) for entry/link/image metadata with `synchronous=FULL`, plus content-addressed original image files and 256 px thumbnails; search is in-memory with `pkg/fuzzy` (no FTS5 in v1). `pkg/kv` is a viable pure-KV alternative.
- Privacy is a P0 design constraint: skip `x-kde-passwordManagerHint` offers before persistence, bound every transfer before allocation, default-paste plain text, no network by default.
- Hyprland 0.57.2 is **Lua-config only**; bind with `hl.bind`/`o.bind`, use `ext-data-control`/`wlr-data-control` (both advertised), and prefer a layer-shell overlay with no open/close animation.
- **Important local conflict:** Omarchy 4.6.2 already ships `omarchy.clipboard` (Quickshell plugin, text+PNG watchers, JSON history, restore-on-source-exit). A new Blood daemon must replace or coordinate with it, not run a second watcher/persister alongside it.

```text
Hyprland hotkey
  -> procheiro-client toggle  --(UDS)-->  daemon
                                            |-- spawn/signal picker
                                            |-- Wayland C shim <-> ext/wlr data-control
                                            |-- capture pipes -> policy -> store -> index
                                            |-- Hyprland IPC (.socket2.sock / activewindow)
                                            |-- SQLite + content-addressed blobs (0700/0600)
                                            '-- Unix socket RPC (0600, SO_PEERCRED)
procheiro-picker (pkg/ui, layer-shell overlay)
  <-- history/query RPC / changed events --> daemon
  -> choose(id, action) -> daemon sets selection -> picker hides -> paste injection
```

---

## Verified environment (2026-12-23)

- Live host is Omarchy 4.6.2 (`/etc/os-release`), Hyprland `v0.57.2` commit `11cbc6c`, Quickshell 0.3.2, `wl-clipboard 2.3.0`, `wtype` installed, `grim`/`slurp` installed; no `cliphist`, `fuzzel`, `rofi`, `wofi`, `walker`, or `wl-clip-persist` installed. [W1 §7, W2 §0, W6 §6; local probes]
- Hyprland 0.57.2 implements both `zwlr_data_control_manager_v1` v2 and `ext_data_control_manager_v1` v1, plus standalone primary selection; only the Lua config API exists (`hl.bind`, `hl.window_rule`, `hl.layer_rule`, `hl.on`, `hl.dsp.*`). [W4 §2.3, §4; W6 Answer; local `hyprctl version -j` and `~/.config/hypr/*.lua`]
- Hyprland does not persist selection contents after the source client exits; it resets selection to NULL. [W4 §3.3, §4; W6 §5]
- Omarchy 4.6.2 has a native clipboard manager plugin `omarchy.clipboard` with a 500-entry JSON history at `$HOME/.local/state/omarchy/clipboard-history.json`, image directory, `wl-paste --watch` text/image watchers, sensitive-hint skip, and `persist.sh` re-offer on empty selection. [W6 §6; verified `/usr/share/omarchy/shell/plugins/clipboard/`]
- Blood v0.0.19 source at `/home/ulezot/Projects/other/blood` (`c6c40ac`). FFI linking of `libwayland-client` and `c_sources` was built and run successfully; `wayland-scanner` is installed. [W1 §4, §7]
- Blood `std` has pathname Unix `SOCK_STREAM` sockets, `std.sys.Poll` (epoll + waker), timers, signals, process spawn with pipes, file locks, atomic writes, permissions. It lacks public `SCM_RIGHTS`/`sendmsg`/`recvmsg`, abstract namespace, Unix DGRAM/SEQPACKET, `memfd_create`, `timerfd`. [W1 §2, §E2]
- Blood `pkg/ui/linux` is a real libwayland-client backend: xdg-shell, optional xdg-decoration/cursor-shape, **wlr-layer-shell** panels/HUDs, wgpu-native/Vulkan, text clipboard via core `wl_data_device` only (text aliases, 4 MiB cap, focus/serial-bound). No data-control, no multi-MIME/image/file clipboard. [W1 §1, §6; W2 §1, §5]
- Local blockers: **wgpu-native v29 is not installed**, so native `pkg/ui` windows build but exit with the missing-renderer message; `pkg/ui` Linux Wayland **IME is compiled out** because the `text-input-unstable-v3` protocol header is absent; AT-SPI is off. [W1 §7; W2 §0, Conflicts; local checks]
- `pkg/fuzzy` local microbenchmark: 100,000 synthetic clipboard lines (3.41 MB), top-50 scan medians 0.15–1.2 ms ASCII, 5.5 ms non-ASCII. Local microbenchmark only, not a general guarantee. [W8 §1.5]
- `pkg/bsqlite` is pure Blood (not a `libsqlite3` wrapper); `pkg/sql/sqlite` adapts it. `pkg/kv` is pure Blood LSM/WAL with transactions, prefix scans, blobs, compaction. [W3 §2, §E2, §E5]

---

## 1. Wayland data-control layer

### Protocol choice

- Target `ext_data_control_manager_v1` v1 (wayland-protocols staging) first; fall back to `zwlr_data_control_manager_v1` v2 (deprecated, latest upstream version). Hyprland implements both; wl-clipboard 2.3.0 prefers ext. [W4 §2.1–2.3]
- Core `wl_data_device` cannot support a background watcher without focus/popup hacks; `wl-paste --watch` refuses core fallback. Primary selection is separate and optional. [W4 §1, §2.4]
- There is no protocol-level secret flag, source app identity, size limit, incremental transfer, or explicit clear signal. [W4 §3.2, §3.4; W9 S1, S10]
- Bind one data device per `wl_seat`; the first `selection` and `primary_selection` arrive on device creation (startup snapshot). Offers announce data_offer → offer(mime)* → selection; event ordering guarantees the MIME list is complete by `selection`. [W4 §3.1]

### Blood boundary [proposal]

Use a small C shim compiled through Blood FFI:

- Link `c_sources` generated by `wayland-scanner` for `ext-data-control-v1`, `wlr-data-control-unstable-v1`, `wl_seat`, and optional primary selection; `libs: ["wayland-client"]`; `@c_fn` callbacks or a queue read by Blood. [W1 §4; W4 §5.2]
- The shim owns protocol proxies/listeners and libwayland dispatch; Blood owns the capture/restore state machine, policy, storage, and IPC. Avoid storing Blood closures in C listener structs; use exported `@c_fn` callbacks or an event queue.
- Raw Wayland wire in Blood is technically possible (framing, dense object IDs, `SCM_RIGHTS` fd queue) but requires FFI transport anyway and adds subtle fd/lifetime risk. Revisit only if dropping libwayland is a hard requirement. [W4 §5.1–5.2]
- `pkg/ui`'s text clipboard can remain for ordinary copy/paste inside the picker; the daemon never uses it for history.

### Daemon state machine (core rules)

1. **Capture immediately on selection**; do not delay capture for debounce (source may exit or be replaced). Coalesce only UI/notification work.
2. On `selection`/`selection(NULL)`: mark the previous offer dead, invalidate/discard its in-flight captures, close stale read fds, destroy the old offer.
3. For each selected MIME, `pipe2(O_CLOEXEC | O_NONBLOCK)`, `offer.receive(mime, write_fd)`, flush, close the local write end, register the read fd in the event loop, read until EOF with hard byte/time cap. Never block the Wayland dispatch loop. [W4 §3.2]
4. Never request every offered MIME blindly; filter to an allowlist/preference and bound MIME count. [W4 §3.5]
5. **Restore:** create a fresh `data_source` per restore (reusing a source is `used_source`), call `source.offer(mime)` for every type **before** `set_selection`/`set_primary_selection`; serve `source.send` asynchronously, handle `cancelled`. [W4 §3.3]
6. **Self-echo:** Hyprland broadcasts the daemon's own `set_selection` back to its data-control device; track expected self-restores and ignore them. [W4 §3.3]
7. **Persistence across source exit:** only re-offer after selection becomes NULL (source exit) if enabled; never immediately replace an external source (defeats paste-once/sensitive semantics). Do not restore sensitive entries. [W4 §3.3, §3.4]
8. Handle `finished`, seat/global removal, Wayland disconnect/reconnect; keep persisted history. [W4 §3.1–3.3]
9. Follow the XML, not Hyprland leniency: Hyprland accepts reused sources and post-selection `offer()`; wlroots/spec reject them. [W4 Conflicts]
10. Primary selection: off by default for history/persistence (Hyprland middle-click/paste semantics; avoid GTK side effects); opt-in `primary: true`. [W4 §2.4, §6]

### Sensitive content policy [proposal]

- If `x-kde-passwordManagerHint` is among offered types, **do not persist/capture into history**; treat unreadable/unknown as sensitive (fail closed). Presence-based skip aligns with wl-clipboard and Omarchy's plugin; Klipper/CopyQ check payload `"secret"`, so presence-only is stricter. [W9 S1–S12; W5 §7; local `capture.sh`]
- Never log payloads, previews, URLs with credentials/query, or window titles. [W9 D10, P3]
- Active-window/app_id exclusion (Hyprland `activewindow`) is optional defense in depth only; it is racy, self-reported, and unavailable for browser-extension copies. [W9 S10; W6 §1]
- Provide a real pause/incognito state that stops capture; "clear history" clears stored rows/blobs/caches and, when the daemon owns selection, the live selection (document that other apps may still hold content). [W9 P0, D7]

---

## 2. Storage, dedup, retention

### Store choice

**Recommended v1:** `pkg/sql/sqlite` over pure-Blood `pkg/bsqlite` with typed rows, migrations, transactions, and BLOBs; set `PRAGMA synchronous = FULL` (the adapter defaults to `NORMAL`, which can lose recent commits on power loss). No FFI, no system SQLite. [W3 §2, Conflicts 2; W7 §4.1; W8 §3.1]

- Keep FTS5 out of v1: `bsqlite` rejects `trigram`/prefix indexes and has no `bm25()`/`highlight()`/`snippet()`, limited MATCH syntax. The README is stale about FTS5 support. [W3 Conflicts 1; W8 §3.1]
- `pkg/kv` is the alternative if SQL friction appears: pure Blood, WAL, MVCC, prefix scans, WiscKey blobs, compaction/blob_gc, crash/model tests; requires manual key schema and no SQL tooling. [W3 §2, Answer]
- `pkg/bsqlite` has no documented `secure_delete`; new files follow umask; place the DB, WAL and shm in a private `0700` directory and create files under `umask 077`; verify `VACUUM MAIN`/checkpoint behavior if claiming scrub. [W9 D6–D9; W3 §2]
- API/security: bind parameters, never interpolate clipboard text; treat DB as untrusted data if using bsqlite directly (open with a `SipKey`; `sql.sqlite` adapter manages the engine). [W3 §2; W9 B3]

### Layout [proposal]

- State root: `$XDG_STATE_HOME/procheiro` (fallback `~/.local/state/procheiro`), mode `0700`, files `0600`, `umask 077`; `blobs/<ab>/<cd>/<blake3>`, `thumbs/...`, DB `history.db`. [W7 §4.1; W9 W6; local Omarchy convention]
- Tables (SQLite):
  - `entries(id, kind, mime, source_mimes, content_hash, text, preview, byte_size, created_at, last_seen_at, last_used_at, seen_count, use_count, pinned, image_hash, url_key, color, search_text, app_id, meta)` with `UNIQUE(kind, content_hash)` and indices on `last_used_at`, `(kind,last_used_at)`, `url_key`. [W7 §4.1]
  - `images(hash PK, format, mime, width, height, has_alpha, animated, frames, byte_size, original_path, thumb_mime, thumb_bytes, thumb_w, thumb_h, created_at)`. [W7 §4.1]
  - `url_entries(entry_id PK, url_canonical, url_fetch_key, url_display, original_text, source_title, source_base_url)` and `link_metadata(url_fetch_key PK, final_url, status, http_status, title, description, site_name, favicon_mime, favicon_bytes, og_image_hash, fetched_at, expires_at, attempt_count, next_retry_at, error_code)`. [W7 §4.1]
- Originals as content-addressed files (write temp → fsync → rename → DB commit; clean orphan on failure); thumbnails as small BLOBs. Dedup key = BLAKE3 hex of raw bytes (or pixel hash if re-encoded duplicates matter); duplicate copy promotes existing entry, increments counts, merges richer metadata. [W7 §4.1]
- Dedup collapse in UI: one row per hash, badges `×N`/last seen, preserving pinned/use_count/first_seen/user label. [W8 §1.4]
- Proposed limits (tunable): text 2 MiB, URL 64 KiB, image raw 32 MiB default / 64 MiB hard cap, 32 MP decoded pixels (128 MiB RGBA), 4096 PNG chunks / 256 MiB inflate cap, thumbnail 256 px longest edge, 1000 entries default, 512 MiB blob quota default, pinned exempt from LRU, TTL optional/off. [W7 §4.2; W9 P0; W3 §3]
- Eviction: LRU unpinned, delete unreferenced image/blob rows and files, compact/checkpoint out of band; "forget" is best-effort logical deletion, not physical erasure on SSDs (state plainly in UI). [W9 D6–D8; W7 §4.1]

---

## 3. Images

- Real clipboard images are multi-format and sometimes mislabelled (GTK/Qt/GIMP/Firefox offer many types; Satty's README pipes PPM labelled as `image/png`; `application/x-qt-image` may be BMP or PNG depending on path). **Sniff magic bytes**, don't trust MIME. [W7 Answer, §1.3, Conflicts]
- Blood `pkg/image` decodes/encodes PNG, JPEG, GIF, WebP (first frame), BMP, QOI, PPM to straight RGBA8; has inspect/probe, resize/resample, flatten/normalize/LOD, dimension/chunk caps; pure Blood, no FFI. No TIFF/HEIC/AVIF/ICO, no EXIF orientation, no animated encode. `pkg/svg` covers bounded SVG subset (icons, not full browser SVG). [W3 §3; W7 §2.2, Not found]
- Pipeline: stream with hard byte cap → sniff (`std.mime.sniff`/`image.inspect`) → header/dimension check before full decode → decode for metadata/thumbnail → BLAKE3 hash → store original bytes + 256 px thumbnail + format/dimensions/alpha/animated flag → UI uploads only visible thumbnails via `Window.upload_image` (straight-alpha sRGB RGBA8). [W7 §2.4; W3 §3; W2 §2]
- Restore: original bytes via daemon data source (fresh source, offered MIME); for formats targets may not accept, optionally PNG-encode on restore. `wl-copy` can offer only one MIME, so rich/multi-MIME restore needs the daemon's native data source. [W7 §2.4, Answer]
- Screenshot flow: `grim`/`slurp`, `hyprshot`, Satty annotation; no OCR found in those tools; defer OCR. [W7 §2.3, Not found]
- PNG/BMP/JPEG/WebP/GIF/SVG preferences; reject huge decoded images before allocation; no network image fetch by default. [W9 A5, P2, P4]

---

## 4. URLs and text semantics

- Text offers come in many aliases (`text/plain;charset=utf-8`, `UTF8_STRING`, `text/plain`, `TEXT`, `STRING`, …); normalize line endings for search/preview but preserve raw bytes/canonical text for paste. [W7 §1.1, §4.3]
- URL/file side formats:
  - `text/uri-list` — RFC 2483: lines CRLF/LF, `#` comments, `file://` vs http(s); use for files and URL lists. [W7 §3.1]
  - `x-special/gnome-copied-files` — first line `cut`/`copy`, then URIs; Nautilus quirks. [W7 §3.1]
  - `application/x-kde-cutselection` — sidecar first byte `1`/`0` for cut/copy; not a secret marker. [W7 §3.1; W9 S3]
  - `text/x-moz-url` — UTF-16LE (sometimes 8-bit) `URL\ntitle` pairs; used by Firefox **and Chromium** for link lists; use source title before any network fetch. [W7 §1.2, §3.1, Conflicts]
  - `text/html` — optional rich sidecar; no HTML parser in Blood; bounded tag scan and entity decode; never render/serve active HTML by default. [W7 §3.1; W9 P4]
  - `application/x-color` and color-literal text → swatch entries (nice-to-have). [W7 §4.5]
- Detection: recognize `http://`/`https://` and `www.` from plain text; trim trailing punctuation/unbalanced brackets; validate every candidate with `std.url.parse`; require host; classify as URL entry only when all non-empty lines are URLs (or one URL), otherwise text entry with link actions. Reject `javascript:`, `data:`, `blob:`, `file:` for browser open. [W7 §3.1]
- Normalize with `std.url.parse` (WHATWG lowercase host/scheme, default ports stripped, dot segments, IDNA UTS #46). Caveats: ASCII `xn--` not validated; no Bidi/ContextJ; no NFC normalization in Blood. Display punycode/untrusted userinfo safely; never show credentials in previews/logs. [W7 §3.2; W8 §4.5, Not found]
- Dedup key: canonical URL **without fragment** for metadata cache/dedup; store full canonical URL (with fragment) for restore and original text for provenance; preserve query order; do **not** strip tracking params on ingest — offer explicit “Copy clean URL” action (`utm_*`, `fbclid`, `gclid`, configurable). [W7 §3.2, §3.5]
- Metadata fetching: **off by default**; fetch only on explicit user action (privacy + unaudited TLS). If enabled: HTTPS only, global addresses, `allow_private_ips: false`, no cookies/referrer/auth, max 3 redirects, connect/headers/total/idle ~3/4/6/3 s, 512 KiB body cap, parse first 128–256 KiB, only `text/html`/XHTML, reject non-2xx; bounded scanner for `<title>`, `og:*`, description, favicon; cache 7 days with backoff; no credentials; `pkg/http` dialer is IPv4-only, no proxy, no HTML parser, no charset transcoder; TLS is unaudited → use audited TLS via FFI or external audited helper for production. [W7 §3.3–3.4; W9 P2; W3 §4]
- URL actions: Open in Browser (validated http/https/mailto via argv `xdg-open` shim; `ui.desktop.open_url` is a Linux stub), Copy Clean URL, Copy as Markdown/HTML link (if title available), Pin, Manual “Fetch preview”. [W7 §3.5]
- Other types worth supporting in priority order: files/URI lists, colors, code/JSON/Markdown tags with `pkg/syntax`/`pkg/md`/`std.json`, emails/paths/commands as tags/actions (never auto-execute), HTML/RTF raw sidecars quarantined. [W7 §4.5]

---

## 5. Search and ranking

- Use `pkg/fuzzy`: pure Blood Smith-Waterman/Gotoh DP, Unicode simple folding, smart-case, fzf-style per-term syntax (`'exact`, `'boundary'`, `^prefix`, `suffix$`, `!inverse`, whitespace AND), top-K heap, allocation-free warm matcher. Local top-50 benchmark above is fast enough for 100k entries; no trigram index needed. [W3 §1; W8 §1, §1.5]
- Search a normalized single-line excerpt (newlines/tabs → spaces, cap ~16 KiB) of the **full** entry, plus URL title/host/path/description and image format/dimensions/tags; show a short collapsed row and full preview. Prior managers search truncated previews only. [W8 §1.3, Answer]
- Ranking [proposal, unvalidated by user studies]: match score primary + modest boosts; keep type as filter:

```text
S(e) = match_score(e, query)
     + 24 * is_pinned(e)
     + 12 * 0.5^(age_days(e) / 7)
     +  8 * min(1, ln(1 + use_count(e)) / ln(11))
     +  4 * min(1, ln(1 + seen_count(e)) / ln(21))
     +  6 * looks_like_url(query) * is_url(e)
     -  2 * min(1, ln(max(1, search_len(e) / 80)))
```

  Tie-break: last_used desc, shorter search text, newest id. Empty query: pinned first, then last_seen desc with frecency tiebreak. [W8 §1.4]
- Filter tokens parsed app-side before fuzzy matching: `type:`/`img:`/`url:`/`text:`/`file:`/`code:`, `app:`, `week:`/`today:`/`before:`/`after:`, `is:pinned`, `is:duplicate`, `is:multiline`, `-` negation; quick filter chips. `Ctrl+R` regex mode uses `pkg/regex` linear matcher with budgets; invalid regex shows inline error. `Ctrl+I` cycles smart/sensitive/insensitive case. OR is not in `pkg/fuzzy.parse_terms` (AND only); add bfzf-style parser later if needed. [W8 §2.2]
- Search latency: synchronous per keystroke from warm in-memory index with top-K limit; coalesce per frame; no unconditional debounce. Keep image decode/highlighting/DB I/O off keystroke path and cancel stale work. [W8 §2.1]
- Dedup collapse with `seen_count`, `last_seen_at`; repeated copy promotes entry. [W8 §1.4]
- Known gaps: no NFC/NFD normalization (add normalization layer or document); `pkg/regex` UCD 16.0.0 vs `pkg/fuzzy`/std UCD 18.0.0; `pkg/fuzzy` is not exact fzf ranking parity. [W3 Conflicts 3; W8 Conflicts 1, 6, Not found]
- Keep FTS5 out of v1; revisit only if history >100k or deep-scan needs exceed the 16 KiB excerpt. [W8 §5.3]

---

## 6. UI and interaction (Hyprland / Omarchy)

### Window and visual design [proposal]

- `pkg/ui` low-level `ui.Window` + `ui.Scene` loop, not `ui.app.run`/Runner, so the app owns the `Window` for `open_layer`, image uploads, and clipboard calls. Use `Window.open_layer(720, 480, "Procheiro", theme, .FloatingPanel {}, WaylandOptions { layer: .Some(.Overlay), keyboard: .Exclusive, ... })`; full-output overlay with centered card matches Omarchy's own clipboard picker and avoids dynamic-margin gaps. Verify `FloatingPanel`/`OverlayHud` focus choices: `OverlayHud` is no-key; `.Exclusive` is required for keyboard input. [W2 §0, §1; W6 §3; W8 §4.4]
- Layout 720×480: search bar 52 px, quick-filter row 32 px, body 362 px (list 300 px + 12 gap + preview 384 px), footer 34 px; 44 px rows → 8 visible rows; 12 px radius, 1 px border; responsive collapse preview below ~640 px; `Ctrl+/` toggles preview; image grid alternate view when `Images` filter active (v1.5). [W8 §4.1–4.2]
- Preview: full raw monospace text with `pkg/syntax` highlighting capped (~64 KiB/1000 lines), line/char/byte counts; image thumbnail + dimensions/format/size/alpha/animated; URL card (host/path/title/description, punycode/userinfo redaction, explicit Fetch button); metadata (source app, time, MIME, counts, pinned). [W8 §2.3; W7 §4.3]
- Theme: read Omarchy `colors.toml`/`[menu]` tokens (background, foreground, accent, selection, muted, borders, named colors) with `ui.tokens` fallback and WCAG contrast validation; selected row shown by border/glyph/bold, not color alone. [W8 §4.3]
- Motion: no open/close animation for the picker (Omarchy rule); at most ~100–120 ms selected-row color transition, instant when animations off/reduced motion; no list stagger. [W8 §4.3]
- Keyboard model: arrows / Ctrl-n/p / Home/End/PageUp/PageDown; Enter paste to previous window; Ctrl+Enter copy only; Shift+Enter paste plain text; Tab multi-select join newline; Ctrl+P pin; Delete delete; Ctrl+1..9 quick pick; Esc close; Backspace on empty maybe close; `?` help; configurable paste shortcut per window class (Shift+Insert default, Ctrl+V regex). [W8 §2.5, §5.1]
- `pkg/ui` Linux quirks: Ctrl maps to `cmd` and Super to `ctrl` in key fields; single-line fields turn tabs/newlines into spaces; no horizontal scrolling; no built-in list selection/scroll-into-view; no system dark/light detection; no fractional scale protocol (manual ui_scale). Handle selection index and `VList.scroll_to` manually, focus search field explicitly. [W2 §2–3, Not found; W8 §4.4]
- Image previews: decode thumbnail → `Window.upload_image(rgba, w, h)` → `View.image`; cache `ImageId`, release on eviction; aspect-fit manually; lazy decode off keystroke path. [W2 §2; W3 §3; W7 §2.4]
- Paste flow: daemon sets selection via fresh data source (or `wl-copy` for simple prototype), picker hides, wait for focus restoration/active window event, then inject paste via Hyprland `send_shortcut`/`send_key_state` (`wtype` is installed as fallback; uinput only opt-in due to `/dev/uinput` privilege). Verify dispatcher behavior on 0.57.2 before shipping; fall back to copy-only if injection fails. `wl-copy` round-trips ownership before exiting, so don't assume immediate paste. [W8 Answer 8, §2.4; W6 §7; W8 Not found]
- `pkg/tui` fallback: mature text-only terminal picker (233 tests), terminal provides IME, no image previews, runs inside a terminal window rather than layer-shell; useful for early development or `--tui`. [W2 §0, §4]
- Known Linux gaps: no Wayland IME (CJK search) unless `text-input-unstable-v3` header/protocol is added/tested; no AT-SPI screen reader; no `wgpu-native` locally → install v29 headers/lib first; `ui.desktop` Linux stubs for open_url/notify/files. [W2 §0, Conflicts; W1 §1]

### Hyprland integration

- Hyprland 0.57.2 is Lua config only. For Omarchy user config: `o.rebind("SUPER + CTRL + V", "Procheiro", "procheiro-client toggle")` or `hl.bind(... exec_cmd ...)`; the local machine has a user override binding clipboard to `SUPER + SHIFT + X`, so document/check existing binding rather than assuming default. [W6 §6–7; local `~/.config/hypr/bindings.lua`]
- Sockets: `$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket.sock` (requests) and `.socket2.sock` (events); close connections promptly; `activewindow` event gives appID/title, `activewindow -j` adds pid/geometry. Source-app attribution is approximate/racy; store app_id (title off by default). [W6 §1; W9 S10]
- Global shortcuts: Hyprland implements `hyprland_global_shortcuts_manager_v1`; XDPH 1.5.0 implements portal GlobalShortcuts; neither assigns keys automatically. Implement only if a resident daemon/UI justifies it; v1 can use an exec bind to tiny IPC client. [W6 §2]
- Layer rules for picker namespace `procheiro-picker`: overlay layer, exclusive keyboard focus, `no_anim = true` / animation none; optional `blur = true`, `ignore_alpha = 0.3`; fresh surface per open. Monitor placement via `hyprctl -j monitors`/`cursorpos -j` if near-cursor later; scale math uses physical width/height + layout x/y + float scale. [W6 §3–4]
- Systemd user unit: `PartOf=graphical-session.target`, `After=graphical-session.target`, `WantedBy=graphical-session.target`, `ConditionEnvironment=WAYLAND_DISPLAY`, optional `HYPRLAND_INSTANCE_SIGNATURE`; `RuntimeDirectory=procheiro`, `RuntimeDirectoryMode=0700`, `UMask=0077`; `Restart=on-failure`. Do not socket-activate the watcher daemon itself (copies before first use would be missed). `Type=simple` is fine; `Type=notify` needs sd_notify FFI. [W6 §7]
- Packaging/autostart on Omarchy: systemd user unit under `/usr/lib/systemd/user/` for a package; personal `o.launch_on_start("procheiro-daemon")` in `~/.config/hypr/autostart.lua` (no restart supervision). [W6 §6–7]
- **Omarchy clipboard coexistence:** either replace/disable `omarchy.clipboard` and its watchers/persister, or do not run a second history/persistence watcher. If replacing, import `~/.local/state/omarchy/clipboard-history.json` + `clipboard-images` into Procheiro on first run (nice migration feature); keep one owner of selection restoration. [W6 §6; local plugin files]

---

## 7. IPC, daemon, and CLI [proposal]

- Unix socket at `$XDG_RUNTIME_DIR/procheiro/procheiro.sock` inside a `0700` dir, socket `chmod 0600`, never abstract; optional `SO_PEERCRED` uid check (needs FFI getsockopt; std lacks public SO_PEERCRED). Same-uid processes are not a security boundary. [W9 W5; W6 §7; W1 §2]
- Framed protocol (length-prefixed BE u32 + JSON via `std.json`, max frame e.g. 1 MiB; no unbounded reads). Commands: `query {query, filters, limit, cursor}`, `get(id, include_bytes?)`, `choose(id, mode)` (copy/plain/paste), `pin/delete/clear/pause/status`, `subscribe` (changed events), `toggle-picker`, `import-omarchy`. Responses carry stable entry ids, never raw display strings as selection keys. [W5 §6.6–6.7; W6 §7]
- Daemon main loop: `std.sys.Poll` over Wayland fd (via shim), capture pipe fds, IPC listener, Hyprland event socket (or separate task), timers via `TimerHeap`; signals via signalfd. `std.sys.Unix`/`Poll` are available; `SCM_RIGHTS` is not public, which is why libwayland should own Wayland fd passing. [W1 §2–3, §E2]
- `procheiro doctor`: check data-control globals, Wayland/Hyprland sockets, storage modes, wgpu-native, Omarchy clipboard watcher conflict, `wl-clipboard` version. Useful standalone CLI.
- Tests: Blood unit tests for token parser/ranking/storage/schema/migrations and C shim; integration against live Hyprland using `wl-copy`/`wl-paste` (text, sensitive hint, PNG, uri-list), guarded so CI doesn't clobber a user clipboard; `pkg/verify`; headless TUI tests while wgpu-native is unavailable. [W8 §5.4; W2 Not found]

---

## 8. Security/privacy priority checklist

**P0**

1. Never persist `x-kde-passwordManagerHint` offers; fail closed when present/unreadable; keep live selection behavior distinct from history. [W9 S12, P0]
2. Real pause/incognito; clear-history also clears owned live selection/previews/caches/thumbnails; state clearly that SSD secure erase is not guaranteed. [W9 P0, D7–D8]
3. Bound all transfers/decodes before allocation: nonblocking pipes, sizes/timeouts, max MIME count, max pixels/dimensions, no unbounded buffers. [W9 W7, P0]
4. MIME allowlist and plain-text default recall; quarantine HTML/RTF/URI sidecars, never auto-serve active HTML or dereference `file://`. [W9 P4–P5]
5. Files: `0700` dir / `0600` files, `umask 077`, O_EXCL/O_NOFOLLOW/O_CLOEXEC, verify ownership/mode, WAL/shm in private dir, content-addressed scratch. [W9 W6, P0]
6. IPC only UDS in runtime dir, 0600, bounded frames, peer uid check; no TCP. [W9 W5, P0]
7. No clipboard content, titles, previews, or URL credentials in logs/notifications/window titles. [W9 D10, P0]

**P1**

8. No network by default; opt-in explicit link-preview fetch with SSRF/redirect/timeout/body limits; use audited TLS for production. [W9 P1–P3; W7 §3.4]
9. Plain-text paste default; warn or sanitize control/bidi characters; never auto-execute commands; URL scheme allowlist/userinfo redaction. [W9 A3–A4, P3; W7 §3.2]
10. Source-app metadata optional/defense-in-depth only; don't store window titles by default. [W9 S10, W8]
11. Encryption at rest: do not roll unaudited `std.crypto` for production; FDE + permissions first; if implementing, document keyring/same-user limits; `Secret<T>` lacks `mlock`/`MADV_DONTDUMP` and traps skip `defer`. [W9 D3–D5, B4–B5]

---

## 9. Roadmap [proposal]

**Phase 0 — spikes (de-risk the two seams)**
- Build the C/FFI wayland-scanner shim + Blood probe on the live Hyprland session: connect, bind ext fallback wlr, print offer MIME list on copy (read-only until ready), capture a text pipe, set a source.
- Install/verify `wgpu-native` v29 + `pkg/ui` smoke window; test layer-shell overlay focus with `kb: Exclusive`.
- Test `hyprctl dispatch sendshortcut`/`send_key_state` and `wtype` after closing the picker; decide default.
- Disable/stop Omarchy clipboard watchers for live tests to avoid dual persistence.

**Phase 1 — daemon core**
- Storage schema/migrations, 0700/0600 setup, blob/thumbs store, BLAKE3 dedup, eviction/quota.
- Wayland capture state machine: text/URI/image allowlist, sensitive skip, stale capture handling, source restore + self-echo, pause, primary off.
- Hyprland event subscriber for app_id (title off); Unix socket server + framed IPC; CLI `doctor/list/get/delete/clear/pause`.
- Systemd user unit + Hyprland Lua bind.

**Phase 2 — search/index**
- In-memory index from SQLite; `pkg/fuzzy` warm matcher; filter tokens + regex mode; ranking formula + dedup collapse; pin/use tracking; persistence-on-source-exit (opt-in/config).
- Tests + benchmark on 100k entries; Unicode normalization decision.

**Phase 3 — picker**
- `pkg/ui` layer-shell `FloatingPanel`, 720×480 split layout, Omarchy tokens, no open motion; search bar, quick chips, `VList` results, preview pane (text/code/image/URL card), keyboard actions, image upload cache.
- Paste flow: choose → daemon restore → hide → wait focus → inject (configurable) with copy-only fallback; loss-of-focus close.
- Migration import from Omarchy clipboard JSON/images; `--tui` fallback if native renderer is not yet available.

**Phase 4 — polish / v1.5**
- Rich multi-MIME restore (files, links), snippets/templates with safe placeholders (`{date}`, `{time}`, `{uuid}`, `{clipboard}`), paste queue/sequential paste, multi-select join, colors/code/JSON/Markdown previews, Copy clean URL, optional manual link preview fetch with audited TLS, global shortcut protocol, IME (`text-input-v3`) + AT-SPI work, optional keyring encryption.

---

## 10. Conflicts resolved

1. **Blood std socket/poll claim (W4 vs W1).** W4 said Blood 0.0.19 std has no socket/poll surface; W1 and the source show `std.sys.Unix` (`std/os/unix.blood:513-707`, `std/sys/unix.blood:47-78`) and `std.sys.Poll` (`std/sys/poll.blood:209,533-570`) exist in `Host` (`std/sys/host.blood:1111`). What is genuinely missing: public `SCM_RIGHTS`/`sendmsg`/`recvmsg`, abstract namespace, DGRAM/SEQPACKET, memfd, timerfd. Follow W1/source.
2. **Storage preference (`pkg/kv` vs SQLite).** W3 leaned `pkg/kv`/plain files; W7/W8 recommended `pkg/sql/sqlite`. Both are pure Blood and viable. This synthesis picks SQLite for v1 (schema/migrations/typed rows, relational URL metadata) with `synchronous=FULL` and FTS5 excluded; keep `pkg/kv` as the alternative if SQL friction appears. Decision is proposer-level, not settled by owner.
3. **Secret hint presence vs payload.** wl-clipboard/Omarchy treat presence as sensitive; Klipper/CopyQ/fcitx compare payload `"secret"`; a `"public"` or malformed value can slip past value-only checks. Policy: skip persistence whenever the hint type is offered (fail closed). [W9 S1–S2, S6; W5 §7; local `capture.sh`]
4. **`wl-paste --watch` capability.** Installed 2.3.0 selects one MIME per event and does not set `CLIPBOARD_TYPE` (that is post-2.3.0 HEAD); man page says wlroots-only while source prefers ext-data-control. A full-fidelity manager needs native data-control, not `wl-paste --watch`. [W7 Conflicts; W4 §2.5; W8 Conflicts 4]
5. **`pkg/bsqlite` README vs code.** README says MATCH unsupported/limited FTS5; code supports limited FTS5 MATCH but not trigram/OR/NOT/NEAR/bm25/highlight/snippet. Trust source, avoid FTS5 in v1. [W3 Conflicts 1; W8 Conflicts 2]
6. **Hyprland config syntax.** Old `bind =`/`windowrulev2`/`layerrule`/`exec-once` are gone in 0.57.2; use Lua (`hl.bind`, `hl.window_rule`, `hl.layer_rule`, `hl.on`, `hl.dsp.*`, Omarchy `o.*` wrappers). [W6 Answer, Conflicts]
7. **Omarchy repo pin.** W8 pinned `basecamp/omarchy`; W6 verified installed 4.6.2 and canonical `omacom/omarchy` source plus local `/usr/share/omarchy`. Prefer local/W6 pins for Omarchy facts. [W6 Source pins; W8 Source pins]
8. **HTML/rich data capture.** W5 says preserve raw bytes per MIME; W9 says allowlist/quarantine active formats. Policy: store canonical plain text + optional raw HTML/RTF sidecar for provenance/preview, never default-recall active HTML/RTF/URI lists; richer restore requires explicit user action/native source. [W5 §6.3; W9 P4–P5]
9. **`pkg/image` "pure Blood" wording.** README mentions libjpeg-turbo/Pillow behavior; manifest has no deps/FFI — those are compatibility targets, not linked libraries. [W3 Conflicts 4]
10. **`pkg/ui` IME prose vs latent C code.** README says no Wayland IME; C has text-input-v3 code but the protocol header is absent, so `CAP_IME` is off today. [W2 Conflicts 1]
11. **`x-kde-passwordManagerHint` vs `application/x-kde-cutselection`.** Only the former is a secret hint; the latter is a file cut/copy sidecar. [W9 S2–S3]
12. **`pkg/ui` desktop clipboard vs core clipboard.** `ui.desktop` file/PNG clipboard is stubbed on Linux; core `Window.clipboard_read/write` is live text-only via core `wl_data_device`. Neither can watch history. [W2 Conflicts 4; W1 §6]

## 11. Gaps / open questions

- No data-control client bindings in Blood `pkg/ui`/std; the C/FFI shim must be built and tested. `SCM_RIGHTS` is unavailable publicly; libwayland should own fd passing.
- `wgpu-native` v29 is not installed; native `pkg/ui` window/IME/layer-shell behavior could not be exercised end-to-end. Install before Phase 0 UI work.
- Wayland IME (`text-input-v3`) and AT-SPI are absent; CJK search and screen-reader support need work or an explicit v1 limitation.
- Hyprland `send_shortcut` / `send_key_state` / `wtype` paste on 0.57.2 is unverified for focus/modifier edge cases; test and keep copy-only fallback.
- No live browser/GIMP/Qt/GTK copy experiments were performed (clipboard left untouched); MIME sets come from pinned app source + installed flags.
- No HTML tokenizer/DOM/charset transcoder in Blood; metadata extraction requires a bounded custom scanner/UTF-8 fallback.
- No NFC/NFD normalization in Blood fuzzy/text; no TIFF/HEIC/ICO decode; no EXIF rotation. 
- `pkg/fuzzy` local benchmark is synthetic; package performance claims elsewhere lack active benchmarks. Tune with real history.
- Hyprland data-control access is unrestricted for same-user unsandboxed clients (clipboard permission PR #10740 still open as of 2026-12-23); no clipboard-history portal exists. Treat file permissions/FDE as defense-in-depth, not a same-user boundary. [W9 W1–W3]
- Omarchy clipboard replacement/disable mechanism is not yet specified; verify plugin disable path before running two writers.
- `ext-data-control-v1` is staging; compatibility timeline unknown. Keep wlr fallback.

## 12. References

Raw findings (each carries its own "Do not use as source of truth" warning and granular citations):

- `docs/research/w1-blood-runtime-ipc-wayland.md` — Blood Wayland support, std Unix/Poll/IPC, FFI linkage, local probes.
- `docs/research/w2-blood-ui.md` — `pkg/ui` Linux backend, layer-shell, widgets, textures, limitations; `pkg/tui` fallback.
- `docs/research/w3-blood-packages.md` — fuzzy/regex, kv, sql/bsqlite, image, http, url, crypto, CLI packages.
- `docs/research/w4-wayland-clipboard-protocols.md` — core/wlr/ext data-control XML, wl-clipboard source, Hyprland source, wire/FFI analysis, state machine.
- `docs/research/w5-prior-art-clipboard-managers.md` — cliphist, clipman, clipse, CopyQ, wl-clipboard, Clipcat, Klipper, GNOME, COSMIC, launchers, feature matrix.
- `docs/research/w6-hyprland-integration.md` — Hyprland 0.57.2 IPC/Lua/rules/scale, Omarchy 4.6.2 clipboard plugin, systemd/autostart.
- `docs/research/w7-images-urls.md` — real-world MIME types, image pipeline/limits, URL detection/normalization/fetch/SSRF, schema.
- `docs/research/w8-search-ux.md` — matcher comparison, ranking, filters, paste flow, layout/wireframe, theme/motion, roadmap.
- `docs/research/w9-security-privacy.md` — secret conventions, threats/CVEs, storage/memory/crypto, hardening checklist.

Primary sources include:

- Wayland / wayland-protocols: `wayland.xml` (v1.26.90, `f2ecaa6`), `ext-data-control-v1.xml` and `primary-selection-unstable-v1.xml` (v1.50, `18c75ca`), `wlr-data-control-unstable-v1.xml` (`1106a4a`); protocol book (`Protocol.md`, `Message_XML.md`).
- wl-clipboard v2.3.0 (`67a7b93`), wlr-protocols, wlroots (`fb74a50`), Hyprland `v0.57.2` (`11cbc6c`) and main (`34a0222`), Hyprland wiki, XDPH `v1.5.0`, Omarchy `v4.6.2` (`ce72105`, repo `omacom/omarchy`) and local `/usr/share/omarchy`.
- Blood v0.0.19 checkout `/home/ulezot/Projects/other/blood` (`c6c40ac`): `std`, `pkg/fuzzy`, `pkg/regex`, `pkg/kv`, `pkg/sql`, `pkg/bsqlite`, `pkg/image`, `pkg/svg`, `pkg/http`, `pkg/ui`, docs/skills/tests; `blood guide ffi|std|ui`.
- SQLite FTS5/secure_delete/VACUUM/WAL docs, RFC 2483/3986, GFM autolink rules, NIST SP 800-88r2, XDG Base Directory spec, unix(7), systemd user-unit conventions, Nautilus/KIO/GTK/Qt/Chromium/Firefox source pins listed in `w5`/`w7`/`w9`.
