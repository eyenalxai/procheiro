# Procheiro Picker UI Guidelines

Strict design law for the picker. Every picker UI change is checked against this document. A rule that blocks the work is a design change to resolve in Linear (map: [PROCH-28](https://linear.app/utbetdix/issue/PROCH-28/map-procheiro-picker-redesign)), not a silent exception.

Scope: `procheiro/picker/` and its picker-only theme/view code. Stack: Blood v0.0.24, `pkg/ui` and `pkg/motion` on Linux/Wayland/Hyprland. No web UI, CSS, or foreign UI toolkit.

Research basis: [OpenCode desktop](research/redesign-opencode-desktop.md), [Blood `pkg/ui`](research/redesign-blood-ui.md), [emil visual craft](research/redesign-emil-visual.md), [emil motion and accessibility](research/redesign-emil-motion.md), and the [current picker audit](research/redesign-current-picker.md), plus the 2026-12-28 deep pass over the `emil-*` skills, OpenCode desktop, Hex, and Blood `pkg/ui`/Linux source. Those research notes are exploratory; this document is the binding standard.

## 1. The laws

1. **Every line of text must fight for its survival.** If deleting it breaks nothing, delete it.
2. **Every border must fight for its survival.** Borders are zero by default; a border exists only when a filled surface, spacing, shadow/glow, shape, or motion cannot do the job.
3. **Clean means subtraction.** Hierarchy comes from spacing, alignment, type, and a tight surface ladder, not decoration.
4. **Motion must earn its frequency, with zero input latency.** Animate non-input state changes that help continuity; keyboard-driven navigation, selection, focus cues, query results, text previews, and hotkey-triggered actions land in the same frame. Nothing delays a keystroke, selection, or exit.
5. **Blood `pkg/ui`, Geist type.** Geist Sans for UI; Geist Mono when monospaced text or fixed-width numerals are needed.
6. **Accessibility is the floor.** Keyboard-first, visible focus, AA contrast, non-color state cues, reduced-motion paths.
7. **One state grammar.** Use the check/dot/surface system in §4.5. Never draw vertical bar rails, never stack three state marks on one control, and never make a state depend on color alone.

## 2. Text survival test

Visible interface text means chrome, labels, placeholders, counts, hints, statuses, errors, and empty states. User content (search query, clipboard text, URLs, file content) and non-visible accessibility labels are exempt from deletion but not from typography rules. The selected/active check mark is a decorative shape glyph (`CHECK_MARK_GLYPH`), not interface copy; it is hidden from assistive text and excluded from the copy inventory.

A visible string survives only if all five are true:

1. **It has a named job.** It changes a decision or action, or reports state that cannot be shown faster with shape, color, or motion. Write the job in the copy inventory.
2. **It is not a duplicate.** State appears once and only once per surface. No triple pin cue (`★`, `pinned`, `PINNED`), no “offline preview” plus an offline explanation, no repeated empty message in list and preview, no missing-field placeholders.
3. **It does not explain the obvious.** No permanent shortcut legend, no “Offline card: no metadata or favicon fetched.”, no tooltip prose in the layout. Shortcut help is on demand (`?` / `F1`) or a single contextual hint.
4. **It uses the user's words.** Sentence case; concrete nouns and verbs; one word when one word works. No internal jargon, no “Submit” / “Invalid input” / “Something went wrong”, no “please”, no exclamation marks.
5. **It fits.** It cannot clip or reflow at rest. Truncation uses the single `…` character (never `...`) and the full value remains reachable in preview or accessibility text.

Deletion test: for every element on the screen, ask **“what breaks if this is gone?”** If the answer is “nothing” or “it looks empty”, delete it; do not restyle it.

Copy budgets:

- **Search field:** one short placeholder when empty (`Search`), no permanent result-count fraction. Show a count only when a query/filter is active and the count changes what the user sees; use fixed-width numerals.
- **Filter controls:** compact labels or glyph + label; active state is shown by fill + check shape, not repeated in a mode sentence.
- **Rows:** single-line — one title. Never print MIME, app, byte size, use count, and pin state on every row; surface the details of the selected entry in preview.
- **Preview:** clipboard content is the point; chrome is at most one compact metadata line. No explanatory notes about what was not fetched, no duplicated title and URL. Loading copy is `Loading image…`.
- **Footer:** no shortcut wall. Status is at most two words (`Copied`, `Copy failed`, `Delete failed`) and appears only when an action changes state; empty when idle. Failure states use the danger role; confirmation states stay neutral.
- **Empty and error states:** one or two short lines only when each line has a job — the specific state and the action that resolves it (`No matches` + `Clear search`, `Nothing copied yet` + `Copy something to start`). Errors name the cause and recovery in at most eight words. Never duplicate the message across two panes. Omit missing optional metadata; never print `unknown`.
- **Modes:** regex/case state uses a compact label only when non-default; regex errors show one inline line, not a sentence in two places. Every mode label is measured and fitted to its slot; it never overflows or clips mid-glyph. Distinguishing suffixes (for example Sensitive vs Insensitive) must remain distinguishable.

Maintain a copy inventory for every gallery state: `node key`, `string`, `job`, `why a non-text cue cannot do it`. A string with no row does not ship. Decorative shape glyphs (`CHECK_MARK_GLYPH`) are exempt because they are icons, not text.

## 3. Border survival test

A **border** is any `border_w > 0` stroke, divider/rule, outline, hairline, ring, or 1 px box-shadow used as an edge. Content inside an image is not UI border. Scrollbar thumbs are not borders.

Default: **zero borders**. The following are banned outright:

- Root/window frame, card, preview card, list, footer, search field, chips, buttons, rows, badges, empty/error containers.
- Row or section dividers; separators above/below a footer; rules under a search row.
- Hairlines added only to make a flat surface “pop”.
- Decorative rings, brand-colored outlines, gradient borders, glass rims.

A border may survive only if **all** of these hold:

1. It carries essential meaning or separation that filled surface levels, spacing, shadow/glow, shape, and motion cannot carry at AA contrast.
2. It meets **3:1** non-text contrast against the adjacent surface if it carries state/focus; a purely decorative line fails automatically.
3. It is listed in the border register: node key, job, why non-border cues fail, color/contrast, dark/light behavior, fallback.

This deliberately goes further than both OpenCode desktop (which keeps a few structural hairlines) and the general `emil-surfaces` rule (which keeps separation borders): there are no divider lines and no hairline edges in the picker. Separation must come from space, fill levels, and shape.

Approved substitutes, in order:

- **Depth (the one registered elevation):** a transparent layer margin (`WINDOW_MARGIN = 14 pt`) around one opaque rounded base card (`RADIUS_WINDOW = 16 pt`) with one soft black exterior shadow (`CARD_SHADOW_BLUR = 4`, `CARD_SHADOW_DY = 1.5`, alpha `0.45` dark / `0.22` light). The shadow belongs to the card only; never give every row, chip, or plate a shadow. The layer surface must actually expose compositor alpha; when it cannot, stay opaque and rely on the surface ladder.
- **Chrome plates:** the base card is `base`; search field, filter chips, list pane, and preview pane sit on `surface` plates; list plate inset is `4 pt`; the focused search field, focused rows, and selected rows use their own roles from the surface ladder. When `preview_blank()` is true (empty library, no matches, daemon unavailable), Side/Stacked omit the preview plate and the list owns the full body width and height; the pane returns with content. No borders, blur, glass, gradients, or ornament.
- **Selection:** a distinct solid `selected` step (never equal to `raised`/focus) plus one accent check glyph in a reserved indicator slot (leading on rows, trailing on filter chips/trigger). Check marks are decorative glyphs (`✓` text glyph) or simple paint primitives — never vertical bars/pills/rails. A solid indicator shape is not a 1 px border and must still pass 3:1 if it is the only cue.
- **Focus:** raised surface + neutral `focus` ink + one neutral focus dot (6 pt) in a reserved slot. Focus is always visible on the next frame, never fades in from zero, and is never the same fill as `selected`. Never rely on the toolkit's default outline; if a WCAG-visible focus ring is ever unavoidable it is the only permitted registered border and never a 1 px hairline or brand-colored ring.
- **Hover/press:** hover step + optional 4 pt neutral leading dot only when the control is neither selected nor focused; press uses the `pressed` step and `0.97` scale on chips/trigger/buttons; rows change fill only. Selected/focused rows still show pressed feedback. Active filter hover uses the pressed step and keeps its check; no hover dot stacks on an active filter.
- **Grouping:** whitespace, alignment, and a panel fill; no lines between rows or sections. Row surfaces are separated by `4 pt` gaps (`36 pt` visual surface inside a `40 pt` target slot), never touching slabs.
- **Image edge:** pad the image on a `surface` plate; no image outline hairline. If an image still merges into its plate, the only permitted image-edge exception is an inset pure-black 10% (light) / pure-white 10% (dark) 1 px edge, registered with the contrast and alternative check.

Current populated states have **0 borders**. The card exterior shadow is the sole registered elevation; any other border or shadow fails review.

## 4. Surfaces, color, and theme

- **One source of truth.** Semantic roles live in the picker palette/theme module; no raw hex, RGB, or ad hoc mixed colors in `draw`. Roles: `base`, `surface`, `raised`, `selected`, `hover`, `pressed`, `accent`, `focus`, `text`, `muted`, `danger`, `success`. Delete border roles unless a registered focus ring needs one; update contrast validation to check only pairs that actually render. `focus` is a dedicated neutral high-contrast role; accent is allowed only if a distinct focus token is validated at 3:1, never as a default brand-colored ring. Author and derive tones in OKLCH (fixed hue ramps, role-based dark accents) and convert to straight-alpha sRGB at the token boundary.
- **Surface ladder.** `base` (card), `surface` (plates/controls), `hover` (hover step), `raised` (focused row/control surface), `selected` (distinct selection step, derived on the accent hue as a solid low-chroma tint), `pressed` (stronger press step). `selected` is never equal to `raised`; dark mode is not inverted light mode — raised/selected dark surfaces get lighter/more present, with verified luminance steps; never rely on shadow alone on dark. Tints in dark mode are solid role values, not low-opacity accent over the background.
- **One depth cue per surface.** Never combine border + shadow + ring + gradient on one surface. The card carries the sole exterior shadow; plates and controls use fills only.
- **Accent is a pointer, not paint.** Accent appears only on the selection/active check glyph; never as decoration, never on every icon, never gradient text. One accent hue; no indigo-purple wash, glowing neon, blobs, glassmorphism, or multiple gradients. If the primary accent is green, use a distinct success role.
- **Contrast floors.** Text, muted text, accent, danger, and success ≥ 4.5:1 against `base`, `surface`, `raised`, `selected`, `hover`, and `pressed`; focus ink/glyphs ≥ 4.5:1 on `base`, `raised`, `selected`, and `pressed`; non-text focus/state markers ≥ 3:1. APCA targets where measured: |Lc| ≥ 75 (90 preferred) for 14–16 px UI/body text, ≥ 30 for placeholders and non-text essentials. Validate over the composited tint, not the raw token; repair contrast by moving lightness, keeping hue. Omarchy tokens that fail fall back to the built-in validated palette.
- **No backdrop blur/frost/native glass.** Blood Linux cannot sample the backdrop; `frost` is macOS-only and synthetic `Style.glass`/`glass_rim` draws a lit surface without blur, so it is banned here as decoration. Translucent fills are allowed only when composited contrast still passes in every state and the wayland surface actually reports a transparent alpha mode; otherwise stay opaque.
- **Every state is designed.** Rest, hover, pressed, focus, selected, disabled, loading, empty, error. No state is color-only: pair surface step with a shape, glyph, icon, movement, or text. Hover/pressed states must not change geometry or text weight.
- **Nested radii.** `inner radius = outer radius − padding` whenever rounded surfaces nest. Use a small scale (4, 8, 12, 16, 20) and at most three radii on screen; avoid pill-everything.

### 4.5 State cue grammar (no bar rails)

| State | Surface | Shape cue | Placement / stacking |
| --- | --- | --- | --- |
| Selected row | `selected` fill | Accent check glyph (8 pt) | Leading reserved slot, one only; never a vertical bar |
| Focused row | `raised` fill + `focus` ink | Neutral dot (6 pt) | Trailing reserved slot; snaps visible, never fades in |
| Selected + focused row | `selected` fill + `focus` ink | Check + focus dot | Two distinct roles; hover dot suppressed |
| Hover row | `hover` fill | Neutral dot (4 pt) | Leading slot, only when neither selected nor focused |
| Pressed row | `pressed` fill | Keeps check and/or focus dot | Fill feedback only; no row scale, no hover dot |
| Active filter chip / trigger | `selected` fill | Accent check glyph (8 pt) | Trailing; hover uses `pressed` fill and keeps check; focus keeps check + neutral dot |
| Focused chip/trigger | `raised` fill + `focus` ink | Neutral dot (6 pt) | Leading reserved slot; active check stays if active |
| Hover chip | `hover` fill | Neutral dot (4 pt) | Leading slot; never on active/focused controls. The fallback trigger is always active and follows the active-filter row |
| Pressed chip/trigger/button | `pressed` fill + `0.97` scale | Keeps check/dot | Release outside cancels |
| Action buttons (Clear search / Close) | `raised` idle, `pressed` hover/press, **`focus` fill with `base` ink** when focused | No extra mark needed | Padding `16/12`; visible focus on Enter/Tab, own Enter activation |

Rules: **never draw vertical capsule/bar markers** for selection, focus, hover, or active state. At most one leading shape and one distinct focus dot may appear on a row/chip; never three marks on one control. Selected and focused fills must remain distinct.

## 5. Typography and Geist

- **Families.** Geist Sans for every UI label, input, metadata line, status, and error. Geist Mono only for monospaced content (clipboard text/code preview, URLs/paths) and fixed-width changing numerals. Never a third family; never Geist Mono for chrome labels.
- **Weights.** 400 (Geist Regular), 500 (Geist Medium), 600 (Geist SemiBold) only. Register Geist via `Window.font` on user face slots before first draw; the weight argument is Blood's face weight index `0` regular, `1` medium, `2` semibold, so bind three Sans slots and one Mono slot (for example user slots 16/17/18 = Geist 0/1/2, 19 = Geist Mono 0; wrap them in named constants and never rely on built-in faces 0–6 for Geist). The spec is an exact Fontconfig family/PostScript name (`Geist`, `Geist Mono`) or a font file path if bundled; Fontconfig does not substitute a different family, so verify registration returns true. If the family is unavailable, fall back to Blood's built-in sans/mono and record the fallback; never fail to open. Do not call `Window.font_features` on Linux (unsupported), and do not rely on `letter_spacing`/`tabular_digits` (Android-only); use Geist Mono when fixed-width numerals are needed. Never change weight on hover/selection; use color/fill/indicator. Fonts must be ready on first paint: no fallback-to-Geist text swap in the live picker.
- **Scale.** Three sizes on screen, role-named:
  - `input` 14 pt / 400 — search field.
  - `ui` 13 pt / 500 — row titles, primary labels; 13 / 400 for unprefixed content.
  - `meta` 12 pt / 400 — metadata, status, hints, errors.
  - Preview mono content is 13 pt Geist Mono (the payload owns more weight than metadata); count numerals are 12 pt Geist Mono right-aligned.
  - No UI text below 12 pt. No ALL CAPS text; sentence case in source strings. On Linux, `Font.line_height` is inert for single-line layout/paint and ignored by wrapped paint; use fixed box heights, spacing, and `TextTrim.Cap` for rhythm, and leave `line_height` unset for wrapped preview text.
- **Setting.** Keep tracking at default for body sizes; letter spacing is not applied by Linux shaping, so do not design around it. Tabular numbers for any changing count (Geist Mono when needed). Single line truncation uses `…`; never `...`; the Linux host draws a single-line ellipsis when text overflows, but measured `fit_text_end`/`fit_text_middle` remains the deterministic path for rows, mode labels, and metadata. End-truncate titles and secondary metadata where the start distinguishes values; middle-truncate identifiers, filenames, and paths where the end distinguishes them; never truncate changing numbers or dates. Fit every constrained slot (mode labels, preview metadata, row titles). Truncation always leaves a path to the full value (preview pane, accessible text, or expand affordance). Preview measure caps near 65 characters (45–75 range) and wraps without clipping; wrap unbreakable URLs/hashes rather than letting them punch out.
- **Punctuation and emphasis.** Use real typographic characters (`…`, en dash only for real ranges, no em-dash connectors in UI copy). Bold for UI emphasis, not italics; never underline non-links; no gradient text; hover changes color, never weight. Prefer periods and commas for authored UI microcopy; keep source strings straight-quoted.

## 6. Layout, spacing, density

- **Frame.** The layer surface supports programmatic/compositor size changes and responsive geometry (no live user resize); treat the viewport as data. Geometry = one transparent `14 pt` outer margin, one rounded base card (`16 pt` radius) inset inside it, then responsive inner insets (`12/16/20 pt`). `layout.content_width/height` subtract the margin and inner insets. The default seed is 720×480; output-frame clamping is documented in README.
- **Scale.** Spacing steps: 4, 8, 12, 16, 20, 24, 32. Use parent `gap`, not per-child margins. Leading lines align at the shared `16 pt` content inset: search text (`SEARCH_PADDING_X = 16`), list titles (`LIST_PLATE_PADDING 4 + ROW_PADDING_LEFT 12`), preview content (`PREVIEW_PADDING = 16`), and footer status (`FOOTER_PADDING_X = 16`). One outer inset rhythm; no nested cards where one surface and spacing suffice.
- **Rows and lists.** The virtual row stride is the `40 pt` target slot. The visual row surface is `36 pt` tall inside it (`ROW_INSET_Y = 2`), leaving a `4 pt` vertical gap between adjacent surfaces so fills never touch. The list sits on a `surface` plate with `4 pt` padding; `list_height_for` subtracts that padding, and `LIST_ROW_FLOOR = PICKER_ROW_HEIGHT + LIST_PLATE_PADDING * 2` (48 pt) is the one-row body/scroll floor including the 8 pt plate padding.
- **Targets.** Pointer targets have at least 40×40 pt hit areas, even when the visual mark is smaller; coarse-pointer/touch contexts raise this to 44×44 pt. Adjacent hit areas never overlap. Rows are full-width targets 40 pt tall. Always support keyboard equivalents; hover is enhancement only.
- **Stable dimensions.** Reserve space for counts, mode slots, icons, pins, badges, images, loading, and errors so content never jumps; every row reserves its trailing pin slot whether or not the entry is pinned. Never add padding, weight, or a border on hover/selection (use pre-reserved indicator geometry). Start a quiet loading indicator after about 150 ms and keep it visible at least 300 ms once shown, holding that minimum across entry changes instead of blinking off; no skeleton shimmer for operations under 300 ms. Image boxes use fixed aspect-fit dimensions before upload. Footer hides in trigger fallback and below `340 pt` height; root scrolls when search + `LIST_ROW_FLOOR` (one 40 pt row plus 8 pt plate padding) cannot fit.
- **Density.** Favor fewer visible controls with clear grouping over a toolbar of chips. Content (clipboard text/image) owns the visual weight; chrome recedes. When a region looks empty, fix hierarchy or spacing — never add filler text, icons, dividers, or cards. No fade mask over scrollable list/preview content; use a thin scrollbar or real clipping. First paint shows the real state (theme, focus, content), never a default-then-correct flash.
- **Focus persistence across list changes.** Keyboard focus on a row is keyed by the stable entry id, not the visible row index. When filters/search/delete/pin remove the focused entry, focus normalizes to search (or the next/previous row if scope adds it); the live loop reconciles engine focus to search when the focused node disappears. Focused Clear search also normalizes to search when the button leaves the tree.

## 7. Motion: earned motion, zero latency

**Law:** state changes on the animated channel get designed, interruptible motion. Nothing blocks input, hides content until an animation completes, or makes a repeated action feel slow. Motion is rich only where frequency permits it.

**Project override, bounded:** the `emil-*` skills and OpenCode desktop treat hotkey-launched picker opens and keyboard navigation as instant. This project keeps one bounded exception: the panel container may run a `0.17 s` scale `0.98→1` / wash entrance on the Full channel, never gating input, with text and hit targets readable on frame 1. Everything in the keyboard-driven loop — query results, selection fill/check, focus cues, text/URL preview swaps, hover on rows, key repeat — is instant. Do not extend this override to selection or focus animation.

Blood primitives this relies on: `ui.Style` transitions (`animate: true` or `transition: .Curve(motion.Spring)`) animate only scale, opacity, radius, border width, bg fill RGBA, and FLIP X/Y; `fade_enter`/`fade_exit`, `enter_dy`, `v.spring`, `v.spring_size`, `cmds.animate` (pinned X/Y/alpha/scale/size/radius/fill tracks), and `MotionPref.Full/Reduced/Instant` cover the rest. State overrides `hover_bg`/`pressed_bg` are Paint-only and never transition; style transitions start only on `Msg` rebuilds, not Paint/Relayout/Viewport/Motion; `fade_enter` only affects new nodes under an existing parent. Shadows, gradients, glass, text ink, and border color do not style-transition. `Style.rotation` and `group_opacity` do not render on Linux; there is no `Style.translate` (use FLIP X/Y or motion X/Y). No backdrop blur/frost/native glass exists; do not design around them.

**First-frame and exit caveat:** a layer surface opened fresh has no previous frame to transition from, and hiding unmaps the layer. An entrance therefore needs an explicit initial frame and subsequent retarget (or an app-owned track/clock), verified headlessly; never start readable content at opacity 0. A visible exit may play only inside the surface if it does not delay copy/paste, focus return, or unmapping; close snaps.

### 7.1 Two channels

- **Instant channel (zero animation):** typed query text and result content, caret, selected-row surface/check, focus dots/ink and focus fills, row hover fill/dot, text/URL preview swaps (no outgoing text ghost), key-repeat navigation, theme switches, initial content (present and interactive on frame 1), and scroll tracking. Selection and query results land in the same frame as input. Check glyphs and focus dots never fade in.
- **Animated channel:** panel entrance (bounded override), filter chip fill transition, image→image preview ghost, image reveal, pin/delete row exit/reflow, status/confirmation, chip/trigger/button press scale, chip/trigger/button hover fill (150 ms), regex-error fade, loading delay/minimum timing. The animation is never the only state cue.
- If an element is on the Instant channel, nothing around it may visually trail the input.

### 7.2 Timing and springs

Use Blood `pkg/motion`/`ui.motion` tokens as the vocabulary; do not invent parallel curves. Product UI enters and settles within ~300 ms, exits shorter, and uses critically damped springs unless a tiny confirmation bounce is intentional. Use `motion.Spring { duration, bounce }`, not `Spring::new`.

| Event | Motion | Token / target | Reduced / Instant |
| --- | --- | --- | --- |
| Panel open | scale 0.98→1, 6 pt drift, surface wash; readable frame 1 | `PANEL_SPRING` 0.17 s, ≤180 ms | snap scale/rise; optional fade / snap |
| Panel close | snap — never delay copy/focus/unmap | none | snap |
| Filter chip fill | entering active SNAP 0.25 s; leaving uses hover transition 0.15 s; check snaps | `SNAP.enter` / `LEAD.enter` | fade / snap |
| Selection check | instant; no fade, no sliding bar | none | instant |
| Focus dot/ink/fill | instant visible next frame; no fade-in; leaving focus snaps | none | instant |
| Text/URL preview swap | new content readable same frame; **no outgoing text ghost** | none | instant |
| Image→image swap | outgoing image ghost waits while the new image loads, then fades under the incoming reveal for SWIFT exit 0.15 s | `PREVIEW_GHOST_SPRING` | fade / snap |
| Image reveal | fade + scale 0.98→1, no layout change | `SWIFT` 0.20 s | fade / snap |
| Pin/delete row | departing row exit ghost 0.15 s; neighbors REFLOW ≤0.40 s | `SWIFT.exit`, `REFLOW` | fade/snap / snap |
| Status/confirmation | fade + 6 pt rise; failure uses danger role | `SWIFT.enter` 150–200 ms | fade 120–180 ms, no rise / snap |
| Button/chip/trigger press | scale 0.97 on press, settle back | 0.14 s, no bounce | snap scale |
| Hover (chips/trigger/buttons) | fill transition only; ink snaps; active chip/trigger use pressed step | `LEAD.enter` 150 ms | fade / snap |
| Action focus | snap to focus fill + base ink | none | instant |
| Error/regex invalid | inline fade | `SWIFT.enter` 160–200 ms | fade / snap |
| Loading | image stages only: wait 150 ms; show; hold ≥300 ms across entry changes; text/URL previews stay readable; no motion | timers | same timers / immediate |
| Theme switch | instant | none | none |

Never animate `scale(0)`; entrances start at 0.96–0.98. No `ease-in` on UI; use ease-out/springs. Hover-lift on the pointer target itself is forbidden (flicker loop). Avoid double-blending root/overlay layers: incoming readable preview content must not sit under a full-opacity outgoing ghost.

### 7.3 Choreography and interruption

- One entrance per container: the panel opens; its children are already there. Never animate the panel and stagger its children.
- Stagger only on non-keyboard, occasional events; never rows on open, query, filter, or navigation. Steps 30–60 ms, whole sequence ≤300 ms, varied by importance; exits simultaneous and shorter.
- Every sequence retargets from the current presentation value on interruption. Loading/`Shown` timing must hold across selected-entry changes; preview/image runs retarget from current pose. Never wait for an entrance/exit before accepting input, applying state, or closing. Focus and hit targets exist on frame 1.
- Direction matches cause; one lead per event; decoration fades only. No infinite decorative loops; no typewriter text or count-up on first paint.

### 7.4 Reduced motion and performance

- Honor `MotionPref`: `Full` runs the table; `Reduced` removes position/scale/shake/stagger and keeps 120–180 ms opacity/color fades; `Instant` snaps everything. State cues never disappear under reduced motion. Linux exposes no OS reduced-motion signal in Blood `pkg/ui`, so the picker exposes `PROCHEIRO_PICKER_MOTION=full|reduced|instant` (default `full`); that explicit path is part of the contract.
- Live scene uses full motion, not `.prefer(.Instant)`. Gallery captures rest states with `.prefer(.Instant)` while non-golden tests exercise motion.
- Target 60 fps (≤16.7 ms/frame) at 720×480. Animate fill RGBA, opacity, scale, FLIP X/Y, radius/border width, or explicit pinned tracks; avoid layout-triggering properties unless bounded and verified. Keep per-frame draw allocation-free; idle must genuinely idle. Software/low-capability fallback snaps geometry when configured; `pkg/ui` has no automatic fallback.
- `scroll_fade_top` and stretch/fade card compositing are Android-only/no-op on Linux; use clipping. `group_opacity` is a no-op on Linux. Hover/pointer motion is gated to fine pointers where applicable; do not let hover imply state keyboard cannot reach.

## 8. Interaction and accessibility

- **Keyboard first.** Search receives focus on open and stays typing-ready. All actions are reachable from the keyboard. Linux maps Ctrl to `pkg/ui`'s `cmd` modifier; test the real mapping. Esc closes the topmost sheet/clears search/closes in the agreed order.
- **Enter/Space ownership.** Enter copies only when search is focused. On a focused chip/row/filter trigger/action button, Enter/Space activates that control, never the global copy/close shortcut. Delete and Ctrl+P remain selected-entry commands whenever no sheet is open, including while focus is on the search field, a chip, or the trigger: fresh Delete on search queues deletion and its repeat is consumed; Ctrl+P ignores repeat. Key repeat drives only step actions (arrow/Page/Home/End for list/control focus; Up/Down/PageUp/PageDown from search) plus focused search-field text editing (Home/End/Backspace/Left/Right/Space and unmodified printable chars stay in the field); toggles/submits/global shortcuts, command/control/option chords, and shifted step keys ignore repeat, while shifted printable/text-editing keys stay in the field.
- **Sheets isolate keys.** When help, filter, or preview sheet is open, background list navigation/copy/delete/pin shortcuts are not active. Esc closes the topmost sheet; F1 toggles help; Ctrl+/ closes an open collapsed preview sheet and is ignored while another sheet owns keys. Collapsed sheet open/close restores search focus. Focus remains reachable and visible.
- **Pointer and focus retention.** Press feedback starts on pointer-down; activation happens on release over the target; pressing and dragging off cancels and dragging back re-arms. Any non-field pointer press keeps search focused, including presses on blank list/preview/footer space: Press/PressCancel and blank-root pointer presses restore search focus immediately (not only on release), focus echoes do not cancel held-press visuals, and drag-out/cancel/window blur leave search focused and typing-ready. Pointer focus never leaves search on rows/chips/trigger/actions. Hover only enhances; no action is hover-only; hover never steals keyboard selection. `pkg/ui` does not cancel press on wheel/scroll; app handlers must cancel on cancel/up and preserve focus.
- **Focus and selection.** Focus is visible at 3:1 and distinct from selection. Selected rows use the `selected` surface step + accent check; focused rows use `raised` fill + `focus` ink + neutral dot; selected+focused keeps both roles without a third hover dot. Focus dots/ink and filled controls snap on focus acquisition and exit, scoped to the leaving control so unrelated hover/filter fills keep their curves. Keyboard focus is keyed to stable entry identity and returns to search after filters/clear/actions, layout/sheet removals, daemon loss, or when the focused row disappears. Action buttons show a visible inverted focus fill.
- **Error and loading.** Errors are inline at the cause, name the fix, use three signals where available (color + glyph/text), and clear as soon as input is valid; failure footer status uses danger role. Loading always reserves the fixed media box so metadata never jumps, waits ~150 ms before `Loading image…`, keeps it ≥300 ms once shown (including across image entry changes, held text selections, and image failures before the error appears), applies only to image stages so text/URL previews remain readable, and never steals focus.
- **Accessible semantics.** Use `pkg/ui` roles/labels/flags where supported: rows and chips expose `SELECTABLE`/`SELECTED` in the tree; help/preview/filter sheets mark `describe_dialog`; help title is a heading; status uses polite live-region mark where supported; decorative check marks/shapes are inert/hidden. Linux core a11y tree supports these flags for tests, but AT-SPI and desktop live-region announcements are off/unimplemented in this stack — keep every state visible in text/shape too. Icon-only controls get action labels; prefer explicit Unicode glyphs/own shapes over degraded system icon names; no emoji icons (color emoji bitmaps do not render on Linux).
- **Destructive actions.** Do not silently change delete/pin/close semantics outside the scope decision; destructive actions must be clearly recoverable or confirmed per product contract. Keyboard shortcuts never double-fire on repeat unless meant to step.
- **Platform gaps are acknowledged.** Linux `pkg/ui` has no Wayland IME, no AT-SPI live regions, degraded Unicode-map icons, no horizontal scroll, no OS reduced-motion signal, no automatic software motion fallback, and no grapheme-safe shaping/wrap. Keep state available as visible text/shape; leave room for CJK/emoji/diacritics; inspect worst-case data.

## 9. Implementation and verification

- **Blood only.** Picker UI is `pkg/ui` Blood code. Do not add HTML/CSS/JS, web views, or another toolkit. No new package dependency without a map decision. Keep the single-binary architecture.
- **Tokens only.** Define colors, type styles, spacing, radii, and motion tokens once in picker modules; `draw.blood` uses style helpers/tokens, never literal hex or one-off font sizes. `StyleId` is frame-scoped; hoist reusable `ui.Style` values out of loops per `pkg/ui` rules.
- **No default borders/outlines.** Explicitly override toolkit default button/field outlines/focus rings with the borderless focus treatment. `ui.kit` controls mostly draw 1 pt borders/surfaces, so build picker controls from `pkg/ui` primitives (`row_ix`/`button_box`/`on_click`/`Style`) rather than bordered kit defaults. Audit `border_w`, `border_*`, `outline`, `hairline`, and ring shadows; only registered exceptions may remain. Do not use `Style.rotation` or `group_opacity` on Linux (no render path); do not rely on animating shadows/gradients/colors. `focus_for` is opt-in; plain `on_click`/fields have no automatic ring.
- **No `canvas_static_styled` in the live picker.** Offscreen gallery tests can render static canvas overlays, but the live Linux GPU path produced a transparent/blank layer frame when the selected check was a canvas overlay. Draw checks as decorative text glyphs or paint primitives; smoke-test the real windowless compositor preview with a contrasting background, not just offscreen screenshots.
- **Windowless previews only.** Never open the live picker on Hyprland for visual inspection. Use `./procheiro/harness/render_ui_gallery.sh` and `./procheiro/harness/headless_picker_preview.sh`; both must remain deterministic and leave live state untouched.
- **States to capture.** Gallery covers baseline/responsive states (empty, populated text, typed query, filters, regex error, preview failed/loading/ready, preview hidden/all panes, daemon unavailable, image states, long list, light/dark, status, Shortcuts, compact grid/sheet/trigger, scale 2×). Contract tests additionally pin rest/hover/pressed/focus/selected combinations, no-bar invariant, focus retention through release/cancel, keyboard Enter ownership, sheet key isolation, action-button focus, reduced/instant behavior, theme contrast including selected, and mode/meta fit.
- **Known gaps to keep visible.** Worst-case long unicode/grapheme names, full image-filename preview path, destructive delete confirmation/undo, and software-capability auto-snap remain product/scope decisions; do not silently regress existing tests or claim them solved. `style.transition` cannot animate state color overrides; use app state/styles for animated fills.
- **Finish gate.** `blood check`, `blood test`, `blood lint` via the picker build workspace (`./procheiro/verify.sh check`), plus windowless gallery and headless preview with an eye pass over captured states. Do not merge a visual change without border/text/contrast/motion evidence.

## 10. Missed `emil-*` rules recorded by the deep pass

These were missing from the earlier rules or code and are now binding:

- **State bars:** remove all vertical capsule/rail markers; do not stack selection/focus/hover/active bars. Use one coherent check/dot/surface grammar (§4.5).
- **Row density/spacing:** contiguous full-row fills read as crude slabs; reserve `4 pt` gaps with `36 pt` row surfaces inside `40 pt` targets and a `4 pt` list plate inset.
- **Chrome:** borderless flatness without a card/plate ladder reads as no chrome; use the inset `14 pt` margin, rounded base card, one registered exterior shadow, and filled search/list/preview plates. Never add borders/glass/blur/gradients.
- **Selected vs focused:** selected and focused must not share one fill; selected is its own role distinct from raised, pressed, and focus; focus is neutral. Pressed stays visible on selected rows and focused controls, hover stays visible on active filter chips/trigger (selected-row hover suppresses the neutral hover dot per §4.5); active chip hover keeps its check and never stacks a hover dot.
- **Pointer focus flicker:** never blur search on row/chip pointer-down and refocus on release. Restore search on press/cancel, keep the held-press visual through focus echoes, and preserve typing after drag-out/cancel. This was the direct cause of the search bar flicker.
- **Focus animation:** keyboard focus must not animate in from zero; focus dot/ink snaps visible. Row focus uses stable entry identity and normalizes to search when the entry disappears.
- **Keyboard ownership/repeat/sheets:** global Enter must not hijack focused controls; toggles/submits must ignore key repeat; open sheets must isolate background list shortcuts.
- **Preview content and state fills:** text/URL previews snap readable on the same frame and stay readable during an image loading hold; never paint a full-opacity outgoing text ghost over incoming content. Only image→image swaps keep an outgoing image ghost, and its exit starts only once the incoming image is visibly staged, together with the incoming reveal (both wait through any loading minimum, and that minimum holds when switching images during the hold). Focus fills snap on acquisition and exit for the leaving control only (and focus styles never use the press spring); unrelated chip/trigger/button hover and filter-chip fills animate within their listed timings, including active-chip hover-out with the hover curve; press scale is the only geometry animation.
- **Loading:** use the single ellipsis `…`, center the state in the reserved media box, preserve the minimum-shown duration across image entry changes and failures, keep text/URL previews readable during an image hold, and keep the 150/300 ms timers under Reduced (Instant is immediate).
- **Interactive states/buttons:** every actionable control needs a visible focus treatment and real padding; focus fills snap while hover/filter fills follow the motion table (only press scale animates geometry); failed statuses use danger role; loading copy and state semantics are text, not color-only. Trigger fallback behaves as an active filter for hover/focus.
- **Text fitting:** fit every constrained label/meta slot; avoid active mode labels clipping or losing the Sensitive/Insensitive distinction.
- **Blood-Linux realities:** `line_height` is inert on single-line layout/paint; style transitions need `Msg` rebuilds; state hover/press colors are Paint-only; no automatic focus ring; scroll does not cancel press; no OS reduced-motion/live-region; `canvas_static_styled` can render offscreen yet blank the live GPU frame; color emoji bitmaps do not render.

Intentional exceptions kept: zero borders even where `emil-surfaces` allows them; the bounded panel entrance override; env-driven reduced motion because Blood Linux has no OS signal; no undo/confirmation change for delete without a product decision.

## 11. Review checklist

- [ ] Every visible string passes the text survival test and appears in the copy inventory; decorative check glyphs are excluded and hidden; no shortcut wall, “offline preview”, duplicate empty message, or triple pin cue.
- [ ] Default populated state has zero borders; the card exterior shadow is the only registered elevation; no per-row/chip shadow, glass, blur, gradient, or indigo slop.
- [ ] No vertical bars anywhere; at most one leading shape plus one distinct focus dot per control; selected/focused/hover/pressed/active combinations follow §4.5 and remain distinguishable.
- [ ] List rows have visible `4 pt` gaps inside the `4 pt` inset plate; search/list/preview/footer leading lines align; targets are ≥40×40 pt.
- [ ] Geist Sans UI and Geist Mono content/numerals only; sizes 14/13/12 (preview mono 13) from the scale; weights constant on hover/selection; no `...`.
- [ ] Contrast ≥4.5:1 text/accent/danger/success on base/surface/raised/selected/hover/pressed; focus ink ≥4.5:1 on base/raised/selected/pressed; state marks ≥3:1; selected is distinct from base/surface/raised/hover/pressed/focus; all surfaces opaque.
- [ ] Input-to-result, selection fill/check, focus dots/ink, row hover, and text/URL preview swaps are same-frame; check/focus cues never fade in; loading timing holds across entry changes; panel entrance stays bounded and non-blocking.
- [ ] Pointer press keeps search focus from Down through Up/cancel/drag-out, held-press visual survives focus echoes, and typing works immediately afterward; no hover-only actions.
- [ ] Keyboard Enter ownership, key-repeat guards, sheet key isolation, focused-row retirement, and action-button focus/Enter work.
- [ ] Reduced keeps fades and drops movement; Instant snaps; idle stays idle; no `Style.rotation`/`group_opacity`/canvas-static live traps; no animated shadows/gradients/text colors; explicit reduced-motion path exists.
- [ ] Accessibility flags/labels/dialog/heading/status marks are present in the tree; platform gaps are stated honestly rather than promised.
- [ ] Only windowless previews used for visual inspection; gallery and headless preview rendered/eyeballed with a contrasting backdrop; finish gate passes.

## References

- OpenCode desktop research: `docs/research/redesign-opencode-desktop.md`
- Blood `pkg/ui` research: `docs/research/redesign-blood-ui.md`
- emil visual craft research: `docs/research/redesign-emil-visual.md`
- emil motion/accessibility research: `docs/research/redesign-emil-motion.md`
- Current picker audit: `docs/research/redesign-current-picker.md`
- Linear map and decision tickets: PROCH-28 (children PROCH-29–PROCH-37), PROCH-53
