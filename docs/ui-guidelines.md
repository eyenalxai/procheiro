# Procheiro Picker UI Guidelines

Strict design law for the picker redesign. Every picker UI change is checked against this document. A rule that blocks the work is a design change to resolve in Linear (map: [PROCH-28](https://linear.app/utbetdix/issue/PROCH-28/map-procheiro-picker-redesign)), not a silent exception.

Scope: `procheiro/picker/` and its picker-only theme/view code. Stack: Blood v0.0.24, `pkg/ui` and `pkg/motion` on Linux/Wayland/Hyprland. No web UI, CSS, or foreign UI toolkit.

Research basis: [OpenCode desktop](research/redesign-opencode-desktop.md), [Blood `pkg/ui`](research/redesign-blood-ui.md), [emil visual craft](research/redesign-emil-visual.md), [emil motion and accessibility](research/redesign-emil-motion.md), and the [current picker audit](research/redesign-current-picker.md). Those files are exploratory; this document is the binding standard.

## 1. The laws

1. **Every line of text must fight for its survival.** If deleting it breaks nothing, delete it.
2. **Every border must fight for its survival.** Borders are zero by default; a border exists only when a filled surface, spacing, shadow/glow, shape, or motion cannot do the job.
3. **Clean means subtraction.** Hierarchy comes from spacing, alignment, type, and a tight surface ladder, not decoration.
4. **Fully animated to the brim, with zero input latency.** Every eligible state change has designed motion. Nothing delays a keystroke, a selection, or an exit.
5. **Blood `pkg/ui`, Geist type.** Geist Sans for UI; Geist Mono when monospaced text or fixed-width numerals are needed.
6. **Accessibility is the floor.** Keyboard-first, visible focus, AA contrast, non-color state cues, reduced-motion paths.

## 2. Text survival test

Visible interface text means chrome, labels, placeholders, counts, hints, statuses, errors, and empty states. User content (search query, clipboard text, URLs, file content) and non-visible accessibility labels are exempt from deletion but not from typography rules.

A visible string survives only if all five are true:

1. **It has a named job.** It changes a decision or action, or reports state that cannot be shown faster with shape, color, or motion. Write the job in the copy inventory.
2. **It is not a duplicate.** State appears once and only once per surface. No triple pin cue (`★`, `pinned`, `PINNED`), no “offline preview” plus an offline explanation, no repeated empty message in list and preview, no missing-field placeholders.
3. **It does not explain the obvious.** No permanent shortcut legend, no “Offline card: no metadata or favicon fetched.”, no tooltip prose in the layout. Shortcut help is on demand (`?` / `F1`) or a single contextual hint.
4. **It uses the user's words.** Sentence case; concrete nouns and verbs; one word when one word works. No internal jargon, no “Submit” / “Invalid input” / “Something went wrong”, no “please”, no exclamation marks.
5. **It fits.** It cannot clip or reflow at rest. Truncation uses `…` and the full text is reachable in preview.

Deletion test: for every element on the screen, ask **“what breaks if this is gone?”** If the answer is “nothing” or “it looks empty”, delete it; do not restyle it.

Copy budgets:

- **Search field:** one short placeholder when empty (for example `Search`), no permanent result-count fraction. Show a count only when a query/filter is active and the count changes what the user sees; use fixed-width numerals.
- **Filter controls:** compact labels or glyph + label; active state is shown by shape/fill/motion, not repeated in a mode sentence.
- **Rows:** at most two lines — one title, one metadata line only when it distinguishes entries. Never print MIME, app, byte size, use count, and pin state on every row; surface the details of the selected entry in preview.
- **Preview:** clipboard content is the point; chrome is at most one compact header/meta line. No explanatory notes about what was not fetched, no duplicated title and URL.
- **Footer:** no shortcut wall. Status is at most two words (`Copied`, `Deletion failed`) and appears only when an action changes state; empty when idle. A single learnable shortcut hint may appear contextually or in an on-demand help view, never as a permanent legend.
- **Empty and error states:** one or two short lines only when each line has a job — the specific state and the action that resolves it (`No matches` + `Clear search`, `Nothing copied yet` + `Copy something to start`). Errors name the cause and recovery in at most eight words. Never duplicate the message across two panes. Omit missing optional metadata; never print `unknown`.
- **Modes:** and regex/case state use a compact glyph or a single short label only when non-default; regex errors show one inline line, not a sentence in two places.

Maintain a copy inventory for every gallery state: `node key`, `string`, `job`, `why a non-text cue cannot do it`. A string with no row does not ship.

## 3. Border survival test

A **border** is any `border_w > 0` stroke, divider/rule, outline, hairline, ring, or 1 px box-shadow used as an edge. Content inside an image is not UI border. Scrollbar thumbs are not borders.

Default: **zero borders**. The following are banned outright:

- Root/window frame, preview card, list, footer, search field, chips, buttons, rows, badges, empty/error containers.
- Row or section dividers; separators above/below a footer; rules under a search row.
- Hairlines added only to make a flat surface “pop”.
- Decorative rings, brand-colored outlines, gradient borders, glass rims.

A border may survive only if **all** of these hold:

1. It carries essential meaning or separation that filled surface levels, spacing, shadow/glow, shape, and motion cannot carry at AA contrast.
2. It meets **3:1** non-text contrast against the adjacent surface if it carries state/focus; a purely decorative line fails automatically.
3. It is listed in the border register: node key, job, why non-border cues fail, color/contrast, dark/light behavior, fallback.

This deliberately goes further than both OpenCode desktop (which keeps a few structural hairlines) and the general `emil-surfaces` rule (which keeps separation borders): there are no divider lines and no hairline edges in the picker. Separation must come from space, fill levels, and shape.

Approved substitutes, in order:

- **Depth:** a surface ladder (window → raised → overlay) plus soft shadow/glow where Blood Linux supports it; radius and spacing do the rest. On Blood Linux, drop shadows are black-only exterior shadows clipped to the window bounds, so a full-window opaque root cannot show one. Either rely on the surface ladder alone, or inset one rounded card inside a transparent layer surface (with transparent outer margin) and verify compositor alpha support; never give every row or chip a shadow. Blood gradients are two-stop linear only; any gradient must have a job and cannot be animated.
- **Selection:** filled surface step plus a solid indicator shape (leading dot/pill/bar, check glyph) and motion. A solid ≥4 pt accent mark is a shape, not a 1 px border, and must still pass 3:1 if it is the only cue.
- **Focus:** raised/tinted surface, neutral high-contrast ink/icon, scale/glow or animated indicator. Never rely on the toolkit's default outline. If WCAG-visible focus cannot be met with non-border cues, one 2 pt neutral high-contrast focus ring is the only permitted border and must be registered; it is never a 1 px hairline and never brand-colored by default.
- **Grouping:** whitespace, alignment, and a panel fill; no lines between rows or sections.
- **Image edge:** pad the image on a `surface` plate or use a soft shadow/glow; no image outline hairline. If an image still merges into its plate, the only permitted image-edge exception is an inset pure-black 10% (light) / pure-white 10% (dark) 1 px edge, registered with the contrast and alternative check.

Current baseline for reference: a populated preview screen shows 10–11 simultaneous 1 px borders. Target for the redesign's default populated state: **0 borders**. Gallery review counts borders per state; any non-zero count must match the register.

## 4. Surfaces, color, and theme

- **One source of truth.** Semantic roles live in the picker palette/theme module; no raw hex, RGB, or ad hoc mixed colors in `draw`. Roles: `base`, `surface`, `raised`, `selected`, `hover`, `pressed`, `accent`, `on_accent`, `focus`, `text`, `muted`, `danger`, `success`. Delete border roles unless a registered focus ring needs one; update contrast validation to check only pairs that actually render. `focus` is a dedicated neutral high-contrast role; accent is allowed only if a distinct focus token is validated at 3:1, never as a default brand-colored ring. Author and derive tones in OKLCH (fixed hue ramps, role-based dark accents) and convert to straight-alpha sRGB at the token boundary.
- **Surface ladder.** Use three levels at most on one screen: `base` (window), `surface` (field/chip/preview plate), `raised`/`selected` (lit row/focus surface). Dark mode is not inverted light mode: raised dark surfaces get lighter/more present, with verified luminance steps; never rely on shadow alone on dark. Tints in dark mode are solid low-lightness role values on the hue, not low-opacity accent over the background (which composites gray and shifts with the backdrop). Adjacent levels must be visibly distinct in both polarities (verify in OKLCH/L* or equivalent, not by eye alone).
- **One depth cue per surface.** Never combine border + shadow + ring + gradient on one surface. Choose the surface ladder plus one soft shadow/glow where Blood supports it; no decorative chains. A shadow is black-only exterior on Linux and is unavailable on synthetic glass surfaces.
- **Accent is a pointer, not paint.** Accent appears only on focus/selection/primary affordance/active filter; never as decoration, never on every icon, never gradient text. One accent hue; no indigo-purple wash, glowing neon, blobs, glassmorphism, or multiple gradients. If a gradient is used at all it must do one functional job; Blood `Style.gradient` is a two-stop linear gradient, so do not design eased multi-stop washes or animated gradients. If the primary accent is green, use a distinct success role.
- **Contrast floors.** Text and essential metadata ≥ 4.5:1 against the composited surface; large text may use 3:1; focus/non-text state cues ≥ 3:1. APCA targets where measured: |Lc| ≥ 75 (90 preferred) for 14–16 px UI/body text, ≥ 30 for placeholders and non-text essentials. Validate over the composited tint, not the raw token; repair contrast by moving lightness, keeping hue. Omarchy tokens that fail fall back to the built-in validated palette. Disabled uses a dedicated muted token, not opacity 0.4.
- **No backdrop blur/frost/native glass.** Blood Linux cannot sample the backdrop; `frost` is macOS-only and synthetic `Style.glass`/`glass_rim` draws a lit surface without blur, so it is banned here as decoration. Translucent fills are allowed only when composited contrast still passes in every state and the wayland surface actually reports a transparent alpha mode; otherwise stay opaque.
- **Every state is designed.** Rest, hover, pressed, focus, selected, disabled, loading, empty, error. No state is color-only: pair surface step with a shape, glyph, icon, movement, or text. Hover/pressed states must not change geometry or text weight.
- **Nested radii.** `inner radius = outer radius − padding` whenever rounded surfaces nest. Use a small scale (4, 8, 12, 16, 20) and at most three radii on screen; avoid pill-everything.

## 5. Typography and Geist

- **Families.** Geist Sans for every UI label, input, metadata line, status, and error. Geist Mono only for monospaced content (clipboard text/code preview, URLs/paths) and fixed-width changing numerals. Never a third family; never Geist Mono for chrome labels.
- **Weights.** 400 (Geist Regular), 500 (Geist Medium), 600 (Geist SemiBold) only. Register Geist via `Window.font` on user face slots before first draw; the weight argument is Blood's face weight index `0` regular, `1` medium, `2` semibold, so bind three Sans slots and one Mono slot (for example user slots 16/17/18 = Geist 0/1/2, 19 = Geist Mono 0; wrap them in named constants and never rely on built-in faces 0–6 for Geist). The spec is an exact Fontconfig family/PostScript name (`Geist`, `Geist Mono`) or a font file path if bundled; Fontconfig does not substitute a different family, so verify registration returns true. If the family is unavailable, fall back to Blood's built-in sans/mono and record the fallback; never fail to open. The current host has Geist and Geist Mono installed via Fontconfig; portability/bundling is settled in the visual-system decision. Do not call `Window.font_features` on Linux (unsupported), and do not rely on `letter_spacing`/`tabular_digits` (Android-only); use Geist Mono when fixed-width numerals are needed. Never change weight on hover/selection; use color/fill/indicator. Fonts must be ready on first paint: no fallback-to-Geist text swap in the live picker.
- **Scale.** Three sizes on screen, role-named:
  - `input` 14 pt / 20 line-height / 400 — search field.
  - `ui` 13 pt / 18 line-height / 500 — row titles, primary labels; 13 / 18 / 400 for unprefixed content.
  - `meta` 12 pt / 16 line-height / 400 — metadata, status, hints, errors; 12 / 18 / 400 Geist Mono for preview text.
  - No UI text below 12 pt. No ALL CAPS text; sentence case in source strings. Leading values are design targets; on Linux `Font.line_height` reserves layout height but wrapped drawing advances at the face's natural line height, so leave `line_height` unset for wrapped preview text and create rhythm with spacing/layout instead.
- **Setting.** Keep tracking at default for body sizes; letter spacing is not applied by Linux shaping, so do not design around it. Tabular numbers for any changing count (Geist Mono when needed). Single line truncation uses `…`; never `...`; the Linux host draws a single-line ellipsis when text overflows, but manual `shorten_line` remains acceptable where deterministic output is needed for rows/gallery. End-truncate titles and secondary metadata; middle-truncate identifiers, filenames, and paths where the end distinguishes them; never truncate changing numbers or dates. Truncation always leaves a path to the full value (the preview pane or an expand affordance). Preview measure caps near 65 characters (45–75 range) and wraps without clipping; wrap unbreakable URLs/hashes rather than letting them punch out.
- **Punctuation and emphasis.** Use real typographic characters (`…`, en dash only for real ranges, no em-dash connectors in UI copy). Bold for UI emphasis, not italics; never underline non-links; no gradient text; hover changes color, never weight. Prefer periods and commas for authored UI microcopy; keep source strings straight-quoted.

## 6. Layout, spacing, density

- **Frame.** Treat the layer surface as fixed for its lifetime (layer-shell size is set at open; no live panel resizing unless the scope decision explicitly adds it). Design inside the agreed geometry (current default 720×480, unless the scope decision changes it).
- **Scale.** Spacing steps: 4, 8, 12, 16, 20, 24, 32. Use parent `gap`, not per-child margins. One outer inset rhythm; align list content, preview content, and search on the same leading line. No nested cards where one surface and spacing suffice.
- **Targets.** Pointer targets have at least 40×40 pt hit areas, even when the visual mark is smaller; coarse-pointer/touch contexts raise this to 44×44 pt. Adjacent hit areas never overlap. Rows are full-width targets at least 40 pt tall. Always support keyboard equivalents; hover is enhancement only.
- **Stable dimensions.** Reserve space for counts, icons, badges, images, loading, and errors so content never jumps; never add padding, weight, or a border on hover/selection (use pre-reserved indicator geometry). Start a quiet loading indicator after about 150 ms and keep it visible at least 300 ms once shown; no skeleton shimmer for operations under 300 ms. Image boxes use fixed aspect-fit dimensions before upload.
- **Density.** Favor fewer visible controls with clear grouping over a toolbar of chips. Content (clipboard text/image) owns the visual weight; chrome recedes. When a region looks empty, fix hierarchy or spacing — never add filler text, icons, dividers, or cards. No fade mask over scrollable list/preview content; use a thin scrollbar or real clipping. First paint shows the real state (theme, focus, content), never a default-then-correct flash. When a focused row is removed, move focus to the next/previous row or back to search.

## 7. Motion: fully animated, zero latency

**Law:** every state change that is not on the keystroke-to-result path gets designed motion. Motion is rich, physical, interruptible, and immediately reversible. It must never block input, hide content until an animation completes, or make a repeated action feel slow.

**Project override, bounded:** the `emil-*` skills and OpenCode desktop both treat hotkey-launched picker opens and keyboard navigation as instant. This project elects the opposite on the animated channel — fully animated — because the redesign direction explicitly asks for it. The Instant channel, zero-latency rule, and reduced-motion path below are the safety contract that makes that override acceptable. The strictest emil reading would make panel open opacity-only ≤120–150 ms; this document allows the small scale/drift in the table below only on the panel container, ≤180 ms, never gating input, with the whole container replacing itself in one gesture and its children already present. Do not use this override to animate query/result/selection input latency.

Blood primitives this relies on: `ui.Style` transitions (`animate: true` or `transition: .Curve(motion.Spring)`) animate only scale, opacity, radius, border width, bg fill RGBA, and FLIP X/Y; `fade_enter`/`fade_exit`, `enter_dy`, `v.spring`, `v.spring_size`, `cmds.animate` (pinned X/Y/alpha/scale/size/radius/fill tracks), `v.canvas` drift, and `MotionPref.Full/Reduced/Instant` cover the rest. Shadows, gradients, glass, text ink, and border color do not style-transition: animate a pre-drawn layer's opacity or an explicit track if you need that effect. `Style.rotation` and `group_opacity` do not render on Linux; there is no `Style.translate` (use FLIP X/Y or motion X/Y). No backdrop blur/frost/native glass exists; do not design around them.

**First-frame and exit caveat:** a layer surface opened fresh has no previous frame to transition from, `fade_enter` applies to nodes mounted under an existing parent, and hiding unmaps the layer. An entrance therefore needs an explicit initial frame and a subsequent retarget (or an app-owned `ui.motion.Track`/`Clock`), verified headlessly; never start with readable content at opacity 0 — keep text and hit targets visible and interactive on frame 1 (animate scale/offset/surface wash instead). A visible exit may play only inside the surface if it does not delay copy/paste, focus return, or unmapping; holding a picker open to perform an exit is forbidden, so close snaps when the layer lifecycle requires it.

### 7.1 Two channels

- **Instant channel (zero animation):** typed query text and result content, caret, selected-row surface/text and hover highlight, key-repeat list navigation, theme switches, initial content (present and interactive on frame 1), and scroll position tracking. Selection and query results must land in the same frame as the input. Resting elements do not animate on mount; only the panel container runs an entrance. On held/repeated arrow keys, snap the accompanying selection animation too so nothing trails the highlight.
- **Animated channel (everything else):** panel entrance/exit, active-filter indicator/morph, selection accent/glow accompaniment, preview swap, image reveal, pin/delete row exit and reflow, status/confirmation, focus halo, chip/button press, empty/error state swap, loading indicator, scrollbar/affordance fades. The selected row's fill may be instant while its accent mark or preview crossfade animates; the animation is never the only selection cue.

If an element is on the Instant channel, nothing around it may visually trail the input.

### 7.2 Timing and springs

Use Blood `pkg/motion`/`ui.motion` tokens as the vocabulary; do not invent parallel curves. Product UI enters and settles within ~300 ms, exits shorter (about 80% of enter), and uses critically damped springs unless a tiny confirmation bounce is intentional.

| Event | Motion | Token / target | Reduced / Instant |
| --- | --- | --- | --- |
| Panel open | scale 0.98→1, 6–8 pt drift, surface wash; text/content fully readable on frame 1 | `SWIFT` or `Spring::new(0.16–0.18, 0.0)`, ≤180 ms | snap geometry; non-content wash fade ≤120 ms / snap |
| Panel close | reverse same direction only if it cannot delay copy/focus/unmap; otherwise snap | `Spring::new(0.12–0.15, 0.0)`, ≤120 ms | snap |
| Chip active indicator | move/morph fill between filter chips | `SNAP` enter 0.25 / exit 0.20, bounce 0 | color/opacity 150 ms / snap |
| Selection marker/glow | spring from current position/tone; row fill itself instant | `LEAD` 0.15–0.22, no bounce; only as accompaniment | opacity 120 ms / snap |
| Preview swap | new content is readable on the same frame; outgoing preview fades/drifts away as a short ghost, or an accent wash settles | ghost exit `SWIFT`, 120–180 ms; no fade-in of incoming readable text | snap / opacity-only ghost ≤100 ms |
| Pin/delete row | departing row fades/slides out; neighbors close gap | exit ≤180 ms `SWIFT`; `REFLOW` 0.30–0.40 settle | fade/snap |
| Image reveal | fade in + scale 0.98→1; no layout change | `SWIFT` 200 ms | fade / snap |
| Status/confirmation | fade + 6 pt rise; confirmation glyph scales 0.7→1 | `SWIFT` 150–200 ms | fade 120 ms / snap |
| Button/chip press | scale 0.97 on press, settle back | 120–150 ms ease-out or critically damped spring, no bounce | snap |
| Hover (chips/buttons, not rows) | fill transition only; ink snaps | 120–150 ms ease-out | snap |
| Focus halo/plate | opacity/scale/fill from current value; any glow is a pre-drawn layer's opacity | 120–150 ms ease-out/`LEAD` | snap |
| Error/regex invalid | inline fade/slide; optional ≤2 px shake, never blocking | 160–200 ms | fade only / snap |
| Theme switch | instant | none | none |

Use only property lanes Blood can interpolate; if a property is not animated by `pkg/ui`, express it with opacity/scale/background transitions or `v.spring` rather than animating layout off the GPU. Never animate `scale(0)`; entrances start at 0.96–0.98. No `ease-in` on UI; use ease-out/springs. Hover-lift on the pointer target itself is forbidden (flicker loop).

### 7.3 Choreography and interruption

- One entrance per container: the panel opens; its children are already there. Never animate the panel and stagger its children.
- Stagger only on non-keyboard, occasional events (for example error/empty-state support elements, never rows on open, query, filter, or navigation). Steps 30–60 ms, whole sequence ≤300 ms, varied by importance; exits are simultaneous and shorter.
- Every sequence retargets from the current presentation value on interruption. Never wait for an entrance/exit before accepting input, applying state, or closing. Focus and hit targets exist on frame 1.
- Direction matches cause: forward/down moves down, up moves up; exits leave the way entries arrived.
- One lead per event; everything else is support (less travel, lighter curve), decoration (fade only), or static. Motion that cannot answer “why does this animate?” in one sentence is deleted.
- No infinite decorative loops (pulsing glow, floating particles, gradient orbs). Functional loading loops are allowed and must stop/settle under reduced motion. No typewriter text or count-up on first paint; real numeric changes may roll only with reserved tabular width.

### 7.4 Reduced motion and performance

- Honor `MotionPref`: `Full` runs the table; `Reduced` removes position/scale/shake/stagger and keeps 120–180 ms opacity/color fades; `Instant` snaps everything. State cues never disappear under reduced motion. Linux exposes no OS reduced-motion signal in Blood `pkg/ui` (the capability is unwired), so the picker must expose an explicit reduced-motion setting/env or compositor detection and call `Scene.prefer(.Reduced)`; that path is part of the scope decision, not automatic.
- Live scene uses full motion, not `.prefer(.Instant)`. Deterministic gallery/tests capture rest states with `.prefer(.Instant)` (or explicit snapshot times) while still exercising the motion-enabled path in a non-golden test.
- Target 60 fps (≤16.7 ms/frame) at 720×480. Animate fill RGBA, opacity, scale, FLIP X/Y, radius/border width, or explicit pinned tracks; avoid layout-triggering width/height/margin/padding unless using a bounded `spring_size` and verified no jank. Prefer Paint-only transitions/canvas drift over per-frame `draw`; keep per-frame draw allocation-free and reserve `v.spring`/app tracks for a few coupled values. Linux emits ticks up to 120 Hz while active (compositor-throttled); idle must genuinely idle — no drifting canvas, no unfinished spring, no long-lived pending timer keeping the active flag on. Avoid double-blending by not fading overlapping children with per-node opacity; `group_opacity` is a no-op on Linux. Software/low-capability fallback snaps geometry like OpenCode.
- Hover/pointer motion is gated to fine pointers where applicable; this is a desktop overlay but do not let hover imply state that keyboard cannot reach.

## 8. Interaction and accessibility

- **Keyboard first.** Search receives focus on open. All actions are reachable from the keyboard; the search field stays typing-ready. Preserve existing bindings and semantics unless the scope decision changes them. Linux maps Ctrl to `pkg/ui`'s `cmd` modifier (see current code); test the real mapping. Esc clears filters/query or closes per the agreed contract.
- **Pointer.** Press feedback starts on pointer-down; activation happens on release over the target; pressing and dragging off cancels and dragging back re-arms; a scroll cancels the press. Press scale 0.97 belongs to chips/buttons and pointer use, not result rows or high-frequency keyboard surfaces. Hover only enhances; no action is hover-only. Do not let pointer hover steal the keyboard highlight.
- **Focus and selection.** Focus is visible at 3:1 and distinct from selection. Focus uses a dedicated focus role — neutral high-contrast by default, accent only when the focus role is distinct and validated — shown as tinted surface plus halo/indicator, never a border except the registered WCAG fallback. Selection uses a filled step + solid mark/check. Selected rows never use the focus color as their only cue. Focus returns to the search field after filters/clear/actions.
- **Error and loading.** Errors are inline at the cause, name the fix, use three signals (color + icon + text), and clear as soon as the input is valid; never stack the same error in two places. Status/empty/error copy follows §2. Loading reserves space, waits ~150 ms before a quiet indicator, keeps it ≥300 ms once shown, and never steals focus.
- **Accessible semantics.** Use `pkg/ui` roles/labels and status semantics where supported even though Linux AT-SPI is off; icon-only controls get an action label; decorative shapes are inert/hidden; list/selection state is represented in the tree, not only visually.
- **Destructive actions.** Do not silently change delete/pin/close semantics outside the scope decision; a destructive action must be clearly recoverable or confirmed per the product contract. Keyboard shortcuts never double-fire on repeat unless meant to step.
- **Platform gaps are acknowledged.** Linux `pkg/ui` has no Wayland IME, no AT-SPI, degraded Unicode-map icons, no horizontal scroll, and no OS reduced-motion signal. Keep all state available as visible text/shape, use accessible roles/labels where the toolkit supports them even if AT-SPI is off, provide a paste-query path, prefer explicit Unicode glyphs or own minimal shapes over system icon names (unknown names become `•`), and never rely on SF Symbols or emoji as icons.

## 9. Implementation and verification

- **Blood only.** Picker UI is `pkg/ui` Blood code. Do not add HTML/CSS/JS, web views, or another toolkit. No new package dependency without a map decision. Keep the single-binary architecture.
- **Tokens only.** Define colors, type styles, spacing, radii, and motion tokens once in picker modules; `draw.blood` uses style helpers/tokens, never literal hex or one-off font sizes. `StyleId` is frame-scoped; hoist reusable `ui.Style` values out of loops per `pkg/ui` rules.
- **No default borders/outlines.** Explicitly override toolkit default button/field outlines/focus rings with the borderless focus treatment. `ui.kit` controls mostly draw 1 pt borders/surfaces, so build picker controls from `pkg/ui` primitives (`row_ix`/`button_box`/`on_click`/`Style`) rather than using bordered kit defaults. Audit `border_w`, `border_*`, `outline`, `hairline`, and ring shadows; only registered exceptions may remain. Do not use `Style.rotation` or `group_opacity` on Linux (no render path); do not rely on animating shadows/gradients/colors.
- **Windowless previews only.** Never open the live picker on Hyprland for visual inspection. Use `./procheiro/harness/render_ui_gallery.sh` and `./procheiro/harness/headless_picker_preview.sh`; both must remain deterministic and leave live state untouched.
- **States to capture.** Gallery covers at least: empty, populated text, typed query, each filter, regex error, preview failed/loading/ready, preview hidden/all panes, daemon unavailable, image states, long list, light/dark themes, copy/pin/delete status, focused search, selected row, pressed chip. Motion validation uses headless tape/frame capture or scripted state transitions, not live windows only.
- **Tests to update with the redesign.** Existing tests pin no-motion (`picker_tests.blood` rejects `.Curve` and asserts non-animated styles), README statements say no motion, and theme tests require border contrast. Update those contracts with the redesign; keep preview/truncation, virtualization, keyboard, and windowless-preview invariants. Add checks for text inventory, border count/register, reduced-motion snap path, and contrast of composited surface pairs.
- **Finish gate.** `blood check`, `blood test`, `blood lint` via the picker build workspace, plus windowless gallery/preview and an eye pass over captured states (if rendering prerequisites exist; record when they do not). Do not merge a visual change without border/text/contrast/motion evidence.

## 10. Review checklist

- [ ] Every visible string passes the text survival test and appears in the copy inventory; no shortcut wall, “offline preview”, duplicate empty message, or triple pin cue.
- [ ] Default populated state has zero borders; any border is registered with job, contrast, and failed alternatives.
- [ ] No glass/blur/indigo slop; surfaces use the three-level ladder; accent is sparse; radii nest correctly.
- [ ] Geist Sans UI and Geist Mono content/numerals only; weights 400/500/600; sizes 12/13/14 from the scale; no weight change on hover/selection.
- [ ] Text contrast ≥4.5:1, focus/state non-text contrast ≥3:1, every state non-color-only, all states designed.
- [ ] Input-to-result is same-frame; animated channel covers every eligible transition; no motion blocks input or delays copy/paste/focus return/unmap; springs retarget; entrances start at 0.96–0.98 with readable content on frame 1; no `ease-in`; no `scale(0)`; exits shorter and same direction.
- [ ] One entrance per container, no stagger on keyboard/high-frequency events, no decorative loops, no layout jump/flicker.
- [ ] `Reduced` keeps fades and drops movement; `Instant` snaps; software fallback is sane; idle stays idle; 60 fps target respected.
- [ ] No `Style.rotation`/`group_opacity` assumptions, no animated shadows/gradients/text colors, no IME/AT-SPI promises; explicit reduced-motion path exists.
- [ ] Pointer targets ≥40×40 pt hit areas; keyboard model and focus management verified.
- [ ] Only windowless previews used for visual inspection; gallery covers all states; finish gate passes.

## References

- OpenCode desktop research: `docs/research/redesign-opencode-desktop.md`
- Blood `pkg/ui` research: `docs/research/redesign-blood-ui.md`
- emil visual craft research: `docs/research/redesign-emil-visual.md`
- emil motion/accessibility research: `docs/research/redesign-emil-motion.md`
- Current picker audit: `docs/research/redesign-current-picker.md`
- Linear map and decision tickets: PROCH-28 (children PROCH-29–PROCH-37)
