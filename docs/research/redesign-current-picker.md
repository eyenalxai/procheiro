# PROCH-33 current picker visual, copy, border, and motion audit

> **Do not use as source of truth.** Exploratory research findings only. Verify every claim against current code, pinned source, or primary documentation before relying on it.

Date: 2026-12-27
Status: partial (visual gallery could not be rendered; findings come from source inspection)

## Answer

The current picker is a static 720×480 layer-shell panel built from `pkg/ui` primitives. It renders a search row (glyph, placeholder, count), six bordered filter chips plus a mode label, a virtualized two-line row list, a bordered preview card, and a single-line footer containing a full shortcut-help string and status text. Every surface carries a 1 px border (root, search field, preview card, footer, all six chips, selected row), and no style opts into `pkg/ui` animation: all `Style` literals inherit `animate: false`, `fade_enter: false`, `fade_exit: false`, `transition: Inherit`, and the scene is created with `.prefer(.Instant)`.

### Rendering attempt

- Deterministic gallery was **not rendered**. `./procheiro/harness/render_ui_gallery.sh` aborted with `missing BLOOD_CC wrapper: /home/gec/.local/bin/wgpu-cc` (`procheiro/build.sh:90`). `BLOOD_SRC=/home/gec/Projects/Other/blood` exists (contains `pkg/`), but `~/.local/bin/wgpu-cc` and `~/.local/wgpu-native` are absent, so the wgpu-native v29 Vulkan prerequisite described in `README.md:61-78` is not met. No PNGs were produced or inspected; `bin/` is git-ignored (`.gitignore:2`).
- `procheiro/harness/headless_picker_preview.sh` likewise requires `$HOME/.local/bin/wgpu-cc` or a prebuilt `PROCHEIRO_BIN` (`procheiro/harness/headless_picker_preview.sh:70-73,112-118`).

## Evidence

### 1. Visible text inventory (every drawn string, with source)

Fixed chrome, present in every state:

| Text / node | Source |
| --- | --- |
| Search glyph `⌕` | `procheiro/picker/draw.blood:196` |
| Search placeholder `"Search clipboard"` | `procheiro/picker/draw.blood:197` |
| Result count `"${visible} / ${entries}"` | `procheiro/picker/draw.blood:198` |
| Filter chips `All`, `Pinned`, `Text`, `Links`, `Images`, `Files` (six buttons) | `procheiro/picker/state.blood:41-49`; drawn `procheiro/picker/draw.blood:204-206` |
| Mode summary `"${pattern} · ${case}"` (`Fuzzy`/`Regex` · `Smart`/`Sensitive`/`Insensitive`), or `"Regex: <error>"` in danger style when regex fails | `procheiro/picker/state.blood:82-103`; `procheiro/picker/draw.blood:208-211` |
| Footer shortcut help: `"↑↓ Move · Enter Copy · ^R Regex · ^I Case · ^/ Preview · ^P Pin · Del Delete · Esc Clear/Close"` | `procheiro/picker/draw.blood:237` |
| Footer status (right side of same row): active `s.status`, else daemon-unavailable message, else empty | `procheiro/picker/draw.blood:26-32,235-240` |

List rows (only rendered when `s.visible` is non-empty; visible window comes from `VList`):

| Text / node | Source |
| --- | --- |
| Kind badge `TXT`, `URL`, `IMG`, `FILE` | `procheiro/picker/state.blood:105-112`; drawn `procheiro/picker/draw.blood:111` |
| Title: entry preview truncated to 30 chars, prefixed with `★ ` when pinned | `procheiro/picker/draw.blood:113-114` |
| Detail: `"${mime} · ${app}${" · pinned" if pinned}"` truncated to 40 chars; app falls back to literal `"unknown"` | `procheiro/picker/draw.blood:7-14,115` |

Empty-list / error state (centered in list pane):

| Text / node | Source |
| --- | --- |
| Daemon unavailable message, `"Regex error: <error>"`, `"No clipboard history"`, or `"No matching clipboard entries"` | `procheiro/picker/draw.blood:16-24,64-68` |

Preview pane, when `.Shown` and a row is selected:

| Text / node | Source |
| --- | --- |
| Header kind label (`TXT`/`URL`/`IMG`/`FILE`), optional `"PINNED"`, and `"offline preview"` | `procheiro/picker/draw.blood:153-158` |
| Empty preview reuses the same `empty_message` text (`"No clipboard history"`, `"No matching clipboard entries"`, daemon/regex message) | `procheiro/picker/draw.blood:149-150` |
| Image status line: `"Decoding image preview…"`, error string (fallback `"Image preview unavailable"`), `"Loading preview…"`, or `"No thumbnail available"` | `procheiro/picker/draw.blood:125-133`; constants `procheiro/picker/state.blood:21-23`; fallback error `procheiro/picker/run.blood:44,51,54` |
| Image title truncated to 64 chars; dimensions line `"${format} ${w}×${h} · ${bytes} bytes"` or `"${bytes} bytes"` | `procheiro/picker/draw.blood:134-139` |
| URL title truncated to 64 chars; full URL clipped to 1024 bytes; note `"Offline card: no metadata or favicon fetched."` | `procheiro/picker/draw.blood:161-164` |
| Text/other preview: preview error (fallback `"Preview unavailable"`, `procheiro/picker/state.blood:22`), clipped text up to `PREVIEW_TEXT_LIMIT` = 8192 bytes (`procheiro/picker/state.blood:20`), or raw `entry.preview` while loading/fetching/idle | `procheiro/picker/draw.blood:166-182`; `procheiro/picker/preview.blood:86-92` |
| Footer meta line: `"${mime} · ${app} · ${bytes} bytes · used ${use_count}"` with `"unknown"` app fallback | `procheiro/picker/draw.blood:184-189` |

Status strings that can replace the footer status text (all in `state.blood`/`run.blood`):

- `"Copied"` (`state.blood:528`), `"Copy failed"` (`state.blood:532`), `"Pinned"` / `"Unpinned"` (`state.blood:552`), `"Deleted"` (`state.blood:575`), `"Delete failed"` (`state.blood:558`), `"No selection"` (`state.blood:679,694,709`), `"Search failed"` (`run.blood:27`), `"Unexpected search response"` (`run.blood:34`), `"Empty search response"` (`run.blood:37`), `"Pin failed"` (`run.blood:61,68,71,117,184`), `"Daemon connection lost"` (`run.blood:6,149,162,174,192,208`), `"Runtime directory unavailable"` (`run.blood:7,317`).

Rough on-screen line counts:

- Empty/daemon-unavailable state with preview shown: search row (3 nodes) + 6 chips + 1 mode + 1 empty message (rendered in both list and preview, i.e. 2 nodes) + 1 hints + 1 status ≈ **15 text nodes**.
- Populated state with preview shown: fixed chrome ~12 nodes + list rows visible in 354 px at 44 px/row (`state.blood:12,17`) = up to ~8 rows × 3 text lines (kind, title, detail) = 24 + preview header 2–3 + preview body 1–4 + meta 1 + hints/status 1–2 ≈ **~45–50 text nodes per screen**, plus one line per additional preview metadata/error field.
- Hidden-preview populated state: ~12 fixed + ~24 row lines ≈ **~36 text nodes**.
- The default chrome alone is ~12 labels; `"offline preview"`, `"PINNED"`, `"unknown"` and the full footer hint line are constant overhead.

### 2. Border, surface, radius, padding, shadow, and color inventory

All values in `procheiro/picker/draw.blood` unless noted. `Palette` fields at `procheiro/picker/theme.blood:29-42`.

| Element | bg / color | border | radius | padding | font / shadow | Source |
| --- | --- | --- | --- | --- | --- | --- |
| Root `root` | `bg=background`, `color=text` | `border_w=1`, `border=border` | 12 | — | `clip_children=true`, `shadow_blur=24`, `shadow_dy=8`, `shadow_alpha=0.35` | `draw.blood:260-270` |
| Search bar row | none | none | 0 | xy(16, 8) | — | `draw.blood:271` |
| Search field | `bg=surface`, `color=text` | `border_w=1`, `border=border` | 8 | xy(10, 4) | font 14 regular; fixed h 34 inside 52 row | `draw.blood:272-280,197`; `state.blood:8` |
| Search glyph | — | — | — | — | accent 15 medium | `draw.blood:300` |
| Filter bar row | none | none | 0 | left/right 16, bottom 8 | — | `draw.blood:281-283`; height 32 (`state.blood:9`) |
| Filter chip (active) | `bg=selected_background`, `color=selected_text` | `border_w=1`, `border=selected_border` | 8 | xy(10, 4) | 12 medium | `draw.blood:35-44` |
| Filter chip (inactive) | `bg=surface`, `color=muted` | `border_w=1`, `border=border` | 8 | xy(10, 4) | 12 medium | `draw.blood:46-54` |
| Body row | none | none | 0 | left/right 12, bottom 8; gap 12 | — | `draw.blood:284-286,216` |
| List pane | none | none | 0 | — | fixed width 300 when preview shown, fill when hidden | `draw.blood:219,227`; `state.blood:11` |
| Selected list row | `bg=selected_background` | `border_w=1`, `border=selected_border` | 8 | xy(8, 0) | fixed h 44; gap 8 | `draw.blood:90-97,110`; `state.blood:17` |
| Unselected list row | none | none | 8 | xy(8, 0) | fixed h 44; gap 8 | `draw.blood:98-100,110` |
| Preview card | `bg=surface` | `border_w=1`, `border=border` | 10 | all 14 | gap 8; `clip_children=true` | `draw.blood:287-294,222` |
| Footer row | none | `border_w=1`, `border=border` (all sides; no `bg`) | 0 | xy(16, 8) | fixed h 34; gap 10 | `draw.blood:295-299,236`; `state.blood:10` |
| Row/header/detail text styles | title `text` 13 medium; detail `muted` 11 regular; kind `accent` 11 semibold (10 when selected); preview labels `muted` 11 semibold; mono `text` 12 mono; errors `danger` 12 regular; empty `muted` 13 regular pad 14 | — | — | — | — | `draw.blood:60-63,101-109,122-124,143-148,209,300-303` |

Count of active border declarations: root, search field, preview card, footer, six chips, and the selected row = **10–11 simultaneous 1 px borders** in a typical populated+preview state (root + search + preview + footer + 6 chips = 10, plus selected row = 11). Note `Style.border_w` is an *inward* border strip on all sides and reserves layout space even when clipped (`BLOOD_SRC` `pkg/ui/slab/slab.blood:368-375`). Footer uses `border_w` without a top-only option, so it draws a full box border (`draw.blood:295-299`).

Token palette (`procheiro/picker/theme.blood`):

- Dark fallback: bg `0x1a1b26`, surface `0x24283b`, text `0xa9b1d6`, muted `0x848cb0`, accent `0x7aa2f7`, danger `0xf7768e`, border = accent, selected bg = text @ 0.08, selected text = accent, selected border = accent @ 0.25 (`theme.blood:48-65,143-156`).
- Light fallback: bg `0xf4f5fa`, surface `0xe9ebf3`, border `0x8b94ab`, text `0x1b1f2a`, muted `0x596273`, accent `0x2b5db3`, selected text `0x1b3f80`, danger `0xb3261e`, selected bg accent @ 0.10, selected border accent @ 0.35 (`theme.blood:54-65,129-142`).
- Omarchy-derived surface is `background` mixed 7% toward `text` (`theme.blood:334-340`). Selected background/border come from `[menu]` tokens with fallback alpha 0.08/0.25 dark and 0.10/0.35 light (`theme.blood:62-65,310-321`).

Border classifications against the "no borders" direction:

- **Structural / possibly needed for window separation:** root border and shadow (`draw.blood:264-269`) — though shadow/contrast could replace it.
- **Selection/focus cues:** selected row border (`draw.blood:93-94`), active chip border (`draw.blood:40-41`) — both already also change bg and text color (`draw.blood:35-55,91-109`), so the border is redundant with the color change. Search field border is the only static field border, not tied to focus (`draw.blood:276-277`).
- **Decorative / redundant:** footer full border (`draw.blood:297-299`), inactive chip borders (`draw.blood:50-51`, six 1 px boxes), search field border (`draw.blood:276-277`), preview card border (`draw.blood:290-291`), root border (`draw.blood:264-265`).

Color tokens / constraints that force visible borders: `border` must clear `CONTRAST_BORDER_MIN = 1.5` against the base background and `selected_border` 1.5 against the selected background (`theme.blood:46,388-393,405-406`); failing values are repaired to `muted`/`accent` rather than removed. Any future border removal will still have to satisfy `Palette.contrast_ok` if tests and acceptance trace require `contrast_ok=true` (`theme_tests.blood:28,35,44,48,51,69,79,89`; `scripts/acceptance.sh:297`).

### 3. Motion / animation audit

- Documentation claims and implements static drawing: `draw.blood:1-2` says "Every node is static: no open/close motion, fades, or list stagger"; `draw.blood:333` says no open/close or list motion; `run.blood:1-3` says no open/close motion; `procheiro/README.md:32-37` and `README.md:292-294` repeat no open/close or list animation.
- Code paths: `run_live` creates `ui.Scene.open` and calls `w.prefer(.Instant)` (`run.blood:333-334`). `render_frame` steps `step_host_with` and presents (`run.blood:274-279`); `draw_picker` only builds styles and nodes (`draw.blood:334-340`). There is no `Cmds.animate` call anywhere in `procheiro/picker/` (messages only attach `cmds.focus` on select/filter/escape, `state.blood:742,746,760`).
- Every `ui.Style` literal in `draw.blood` omits `animate`, `fade_enter`, `fade_exit`, and `transition`. Defaults in `BLOOD_SRC` `pkg/ui/slab/slab.blood:422-431` are `transition: .Inherit`, `animate: false`, `fade_enter: false`, `fade_exit: false`. `.Inherit` can still resolve a property default curve in `pkg/ui/motion`, but picker styles never opt in and `.prefer(.Instant)` snaps all motion (`pkg/ui/slab/slab.blood:428-430`; `pkg/ui/step.blood` motion paths reference `transition`).
- What tests/gallery expect: `picker_tests.blood:73-92` asserts every style has `!animate`, `!fade_enter`, `!fade_exit`, and `transition` is only `.Inherit` or `.Snap` (any `.Curve(_)` fails). `gallery_tests.blood:152-154` also uses `.prefer(.Instant)` for deterministic screenshots; `picker_tests.blood:60,77,98,121,151,182,203,228,246,263,307,341,399,423` use `.prefer(.Instant)` too. So enabling animation requires changing these assertions/README statements and gallery determinism (instant/snap for snapshots or motion-aware capture).

### 4. Theme, contrast, accessibility, and keyboard constraints

- Theme loading: `Palette.load_current` reads `$XDG_STATE_HOME/omarchy/current/theme/colors.toml` and `shell.toml` via `std.sys.state_dir()` (`theme.blood:425-435`); `load_from_dir` reads with I/O/Malformed fallback to `""` (`theme.blood:416-429`); `PROCHEIRO_PICKER_TRACE` logs origin and contrast result (`run.blood:397-402`; `README.md:337-340`).
- Token resolution: `[menu]` keys in `shell.toml` take precedence over `colors.toml` keys; `hyprland.*` placeholders resolve via `[hyprland]` then `colors.toml` underscored/raw keys then `active_border_color`/`accent`/`foreground` (`theme.blood:239-287`). Empty/missing tokens use built-in constants (`theme.blood:276-287,293-295`). Invalid/out-of-range alpha falls back to token alpha defaults (`theme.blood:233-237,285-286`). Polarity comes from `mode` or luminance > 0.5 (`theme.blood:341-344`).
- WCAG validation (`ui.tokens.contrast_ratio`, WCAG 2.1 formula, `BLOOD_SRC` `pkg/ui/tokens/spec.blood:42-67`): text vs background ≥ 4.5, muted vs background ≥ 4.5 (repaired by mixing 72% toward text, else text), accent ≥ 4.5 (else text), danger ≥ 4.5 (else text), selected text vs selected background over base ≥ 4.5 (else text), border vs base ≥ 1.5 (else muted), selected border vs selected effective bg ≥ 1.5 (else accent) (`theme.blood:44-46,362-395`). `Palette.contrast_ok` checks all seven pairs (`theme.blood:397-407`). `theme_tests.blood:11-90` pins these repairs/fallbacks and `contrast_ok(p)` for Omarchy and fallback palettes.
- Selected-state cues: selected row uses background tint + 1 px `selected_border` + selected text recoloring of all three text styles (`draw.blood:89-109`); active chip uses `selected_background` + `selected_border` + `selected_text` (`draw.blood:35-44`). Not color-only exclusively? The selected cue is color-only (no shape/marker/icon), aside from nearest-row layout; chips also color-only. Pinned state has text cues (`★` in row title, `" · pinned"` in row detail, `"PINNED"` in preview header: `draw.blood:12,113,155`).
- Focus indication: search field id is `root/searchbar/search` (`state.blood:269-271`); focus is set with `w.input_with(..., ui.Input.Focus { id: search_id() })` (`run.blood:343`), and refocused after select/filter/clear (`state.blood:742,746,760`). No picker node sets `focus_for`, `pressed_bg`, `hover_bg`, or focus styles; focus rings on buttons/fields rely on `pkg/ui` defaults (`view.blood:1525-1531`, `slab.blood:439,551-552`). Rows are selected by click/keyboard and the search field stays logically focused.
- Text sizes: 10 px (selected row kind), 11 px (details, labels, hints, mode, errors), 12 px (chips, preview mono/errors, thumbnail labels), 13 px (titles, empty message), 14 px (search), 15 px (glyph) (`draw.blood:60-63,102-108,122-124,143-148,194-198,209,278,300-303`). There is no responsive/size preference; `Scene`/window scale comes from host (`gallery_tests.blood:175` uses `.Scale1x`).
- Keyboard bindings implemented in `draw_root_contents` (`draw.blood:313-326`): Escape, Up, Down, PageUp, PageDown, Home, End, Enter, Delete, Ctrl+R, Ctrl+I, Ctrl+/, Ctrl+P (Linux maps Ctrl to `Mods.cmd`, comment at `draw.blood:322`). Semantics pinned in tests: `picker_tests.blood:94-116` navigation, `118-146` filter tokens, `148-176` Ctrl chords/preview toggle, `178-198` pin/delete, `200-222` Escape clears then closes, `224-253` Enter copy and no-selection status, `392-428` unavailable daemon close. Root help table repeats the same bindings (`README.md:311-325`).
- Motion accessibility: picker hard-codes `.Instant` rather than checking reduced motion (`run.blood:334`); `pkg/ui` supports `Transition` resolution including reduced/instant curves (`BLOOD_SRC` `pkg/ui/slab/slab.blood:426-430`), but there is no picker-level reduced-motion path beyond host/global defaults.

### 5. Fixed layout / window / text constraints to preserve

- Window: `WINDOW_WIDTH = 720.0`, `WINDOW_HEIGHT = 480.0` (`state.blood:6-7`); layer-shell `FloatingPanel`, Overlay layer, exclusive keyboard, `exclusive_zone: 0` (`run.blood:385-391`); gallery asserts pixel size exactly 720×480 (`gallery_tests.blood:180-183`); headless preview crops a centered 720×480 region of a 1024×768 headless Sway output (`headless_picker_preview.sh:120-125,198`); images in docs say 720×480 (`README.md:4,292`; `procheiro/README.md:32`).
- Vertical budget: search 52, filter 32, footer 34, body fills remaining (480 − 52 − 32 − 34 = 362; list view height 354 within body padding) (`state.blood:8-12,17`; `draw.blood:195,203,236`). `LIST_VIEW_HEIGHT = 354.0`, `ROW_HEIGHT = 44.0`, `LIST_OVERSCAN = 0.0` (`state.blood:12,17-18`); `VList` built with capacity `count + 64`, heights in engine units, `LIST_OVERSCAN 0` (`state.blood:337-344`), empty list capacity 64 (`state.blood:239-241`). `ensure_selected_visible` scrolls by row units, `PAGE_ROWS = 8` (`state.blood:19,348-360,631-639`).
- Horizontal layout: body gap 12, list pane fixed 300 when preview shown, preview fills remainder (`draw.blood:216-224`; `state.blood:11`); preview pad 14 and gap 8 (`draw.blood:222,287-294`); hidden preview makes list pane fill (`draw.blood:226-229`). Search row gap 10, filter row gap 6, footer gap 10 (`draw.blood:195,203,236`).
- Preview: image box fixed 340×200 (`state.blood:13-14`, `preview.blood:18-45`); decode jobs use those bounds (`state.blood:478-484`); uploaded image node uses returned width/height (`draw.blood:127`); text preview clipped to 8192 bytes (`state.blood:20`, `draw.blood:170`) and URL full text clipped to 1024 bytes (`draw.blood:163`). `clip_preview_text` respects UTF-8 char boundaries and appends `…` (`preview.blood:86-92`); `shorten_line` collapses newlines/tabs/space runs to single spaces and truncates with `…` (`preview.blood:94-121`) at 30 chars for row title and 40 for row detail (`draw.blood:114-115`), 64 for image/URL titles (`draw.blood:134,162`). Row kind `text_box` is fixed 34 px wide (`draw.blood:111`).
- Footer: fixed 34 px row with a ~100-character hint string plus a right-aligned status in the same row (`draw.blood:236-239`); at 720 px width and 11 px font this is the most likely clipping/overflow constraint and must keep or deliberately replace the status/hints contract.
- Tests/harness contracts:
  - `picker_tests.blood:52-54` pins search id path; `picker_tests.blood:73-92` pins static styles; `255-279` pins virtualization node count `< 160`, it should realize `<= 10` rows and scroll to tail; `82-84` dimensions.
  - `preview_tests.blood:15-83` pins aspect-fit dimensions (wide/tall/square/exact/zero), base64 decode, exact-size no-resample, malformed absence, UTF-8 clipping (`"hello…"`, `"é…"`) and whitespace shortening (`"alpha beta gamma"`, `"abcde…"`).
  - `gallery_tests.blood:160-257` renders 16 named states to `$PROCHEIRO_GALLERY_OUT`: `01-empty`, `02-populated-text-preview`, `03-query-typed`, `04-filter-pinned`, `05-filter-images`, `06-regex-error`, `07-preview-failed`, `08-preview-hidden`, `09-daemon-unavailable`, `10-image-loading`, `11-image-decoding`, `12-image-failed`, `13-image-preview`, `14-long-list`, `15-light-theme`, `16-status-copied`. It only asserts headless present/screenshot success and exact 720×480 pixel target, not pixel goldens (`gallery_tests.blood:136-144,180-183`).
  - `render_ui_gallery.sh` delegates to `build.sh --gallery`, which runs the opt-in gallery test in an isolated workspace with `BLOOD_SRC`, `BLOOD_CC` and wgpu-native prerequisites (`render_ui_gallery.sh:8`, `build.sh:90-127`; `procheiro/README.md:127-136`). Output dir default `bin/ui-gallery` is git-ignored via `.gitignore:2`.
  - `headless_picker_preview.sh` requires `sway`, `wtype`, `grim`, `python3`, `PROCHEIRO_BIN` or build prereqs, uses fake daemon fixtures and isolated runtime/state/home (`headless_picker_preview.sh:66-73,91-110,132-143`); it captures 720×480 (`120-125,198`).
  - Root/package READMEs state no config file, static 720×480, no motion, offline preview, no network calls, keybindings table, and theme/contrast behavior (`README.md:10-11,292-340`; `procheiro/README.md:32-72,127-136`).

### 6. Violations of the redesign direction, prioritized

Direction: full redesign on Blood `pkg/ui`, minimal text (each line must fight for survival), no borders by default, clean UI, fully animated to the brim. Current code is the opposite on each axis.

1. **No animation at all, and tests + docs lock it in.**
   - Every node is static by omission (defaults in `pkg/ui/slab/slab.blood:422-431`), `w.prefer(.Instant)` disables all motion (`run.blood:334`), no `Cmds.animate`, no `fade_enter`/`fade_exit`/`transition`/`animate` in `draw.blood` styles; `picker_tests.blood:73-92` asserts all styles remain unanimated, and `gallery_tests.blood:153` uses `.prefer(.Instant)`; docs repeat "no open/close or list motion" (`draw.blood:1-2,333`; `run.blood:1-3`; `procheiro/README.md:32-37`; `README.md:292-294`).
2. **Persistent full shortcut-help line + status on one 34 px footer row.**
   - `draw.blood:237` renders the entire 100-character "↑↓ Move · Enter Copy · ^R Regex · ^I Case · ^/ Preview · ^P Pin · Del Delete · Esc Clear/Close" string at 11 px, with status competing in the same row (`draw.blood:236-239`; height `state.blood:10`). This is the clearest "text that doesn't fight for survival" violation and also a truncation hazard; no test asserts this literal.
3. **Border on every surface and selection state (10–11 simultaneous 1 px borders).**
   - Root, search field, preview card, footer (all four sides), six chips, selected row (`draw.blood:264-265,276-277,290-291,297-299,40-41,50-51,93-94`). Inactive chips and unselected rows also use radius/padding without needed surface, and all borders are mandatory 1 px inward strips (`BLOOD_SRC` `pkg/ui/slab/slab.blood:368-375`). Selection border is redundant because selected bg + text color already change (`draw.blood:91-109`); footer border has no structural role. `theme.blood` further forces border tokens to 1.5:1 (`theme.blood:46,388-393,405-406`) and `theme_tests.blood` pins them.
4. **Preview copy noise and duplicated pin/offline/missing-app metadata.**
   - `"offline preview"` in the header (`draw.blood:157`), `"Offline card: no metadata or favicon fetched."` in URL previews (`draw.blood:164`), `"PINNED"` in the header (`draw.blood:155`), plus `"★"` row title (`draw.blood:113`) and `" · pinned"` row detail (`draw.blood:12`) — three pin indicators for one state. `"unknown"` appears both in row detail (`draw.blood:10`) and preview meta (`draw.blood:186`). Meta lines always spell out MIME, app, byte count, use count (`draw.blood:189`), image format/dimensions/bytes (`draw.blood:136-137`), and URL title is rendered alongside the same URL again (`draw.blood:162-163`).
5. **Default-state chrome that does not earn its pixels.**
   - `⌕` glyph (`draw.blood:196`), `"Search clipboard"` placeholder (`draw.blood:197`), `"N / M"` count (`draw.blood:198`), six always-visible chip buttons (`state.blood:43-48`; `draw.blood:204-206`), and `"Fuzzy · Smart"` mode text (`draw.blood:210`) occupy the 52 px search + 32 px filter bands even when everything is default. The mode label duplicates state already implied by default search behavior and the shortcut string also mentions `^R Regex · ^I Case`.
6. **Two-line dense rows with tiny caption types and hard truncation.**
   - Every row is 44 px with a fixed 34 px kind badge (`TXT/URL/IMG/FILE`), a 30-char title, and a 40-char detail carrying MIME/app/pin (`draw.blood:110-116`; `state.blood:17`), using 10–13 px type with a 11 px muted detail line (`draw.blood:101-109`). The kind badge duplicates information already visible from the preview header and from content; truncation at 30/40 chars hides useful clipboard text (`preview.blood:94-121`; `preview_tests.blood:78-83` pin this behavior).
7. **Empty state duplicated in list and preview.**
   - When there are no entries and preview is shown, `empty_message(s)` is rendered once centered in the list pane (`draw.blood:64-67`) and again in the preview pane (`draw.blood:149-150`), same text from `draw.blood:16-24`.
8. **No explicit focus/animation tokens or motion-safe animation path.**
   - No picker style sets `focus_for`, hover/pressed states, or transitions (`draw.blood:258-305`); focus visibility is entirely inherited from `pkg/ui` defaults (`view.blood:1525-1531`; `slab.blood:439,551-552`). Redesign needs explicit focus indication while removing borders, and an animation system that keeps deterministic gallery/headless capture possible.

## Conflicts

- `AGENTS.md` (updated picker UI direction) asks for a fully animated redesign grounded in `docs/ui-guidelines.md`, but `docs/ui-guidelines.md` does not exist in the repository (checked `docs/`: only `agents/`, `research/`, `verification.md`). Current code/tests/READMEs explicitly require static/no-motion behavior (`draw.blood:1-2,333`; `run.blood:1-3,334`; `picker_tests.blood:73-92`; `gallery_tests.blood:153`; `procheiro/README.md:32-37`; `README.md:292-294`). Repo currently follows the static behavior.

## Not found

- `docs/ui-guidelines.md`: checked `docs/` and repo tree; not present.
- Rendered baseline PNGs: not produced because `~/.local/bin/wgpu-cc`, `~/.local/wgpu-native`, and a gallery build prerequisite are missing (`procheiro/build.sh:90-96`; `README.md:61-78`); therefore no pixel-level description of gallery images (`gallery_tests.blood:185-256`) is included.
- No visual golden/pixel assertions exist in `gallery_tests.blood`; only file emission and 720×480 target size are asserted (`gallery_tests.blood:136-144,180-183`).

## References

- `procheiro/picker/draw.blood` — picker view tree, all visible text nodes, borders/surfaces, styles, keybindings.
- `procheiro/picker/state.blood` — window/layout constants, labels, statuses, preview state, input handling.
- `procheiro/picker/run.blood` — layer-shell window, `.prefer(.Instant)`, daemon/error strings, trace diagnostics.
- `procheiro/picker/theme.blood` — Omarchy token loading, fallback palettes, WCAG contrast validation.
- `procheiro/picker/preview.blood` — image fit and text shortening/clipping.
- `procheiro/picker/picker_tests.blood`, `theme_tests.blood`, `preview_tests.blood`, `gallery_tests.blood` — contracts and gallery states.
- `procheiro/README.md`, `README.md` — documented picker behavior and windowless preview workflow.
- `procheiro/harness/render_ui_gallery.sh`, `procheiro/harness/headless_picker_preview.sh`, `procheiro/build.sh` — preview/gallery prerequisites and invocations.
- `BLOOD_SRC` `/home/gec/Projects/Other/blood/pkg/ui/slab/slab.blood:357-475` and `pkg/ui/tokens/spec.blood:42-67` — style defaults, border reservation, WCAG contrast function.
