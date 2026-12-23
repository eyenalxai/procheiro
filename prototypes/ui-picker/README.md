# Throwaway prototype: pkg/ui layer-shell clipboard picker

This branch answers PROCH-10 only. It is not Procheiro v1 and is not a source of
truth. Delete the branch after the owner's reaction.

## Question

Can Blood `pkg/ui` build a clean layer-shell picker on Hyprland 0.57.2 (720×480
`FloatingPanel`, exclusive keyboard, search bar + virtualized results + preview
pane, Omarchy `[menu]` tokens, no open/close motion)? Report focus, scale,
keyboard-mapping, and image-upload issues.

## Run

Requires the installed Blood 0.0.19, Clang, and wgpu-native v29 under
`~/.local/wgpu-native` with the `~/.local/bin/wgpu-cc` wrapper described in
PROCH-7. `BLOOD_SRC` defaults to `/home/ulezot/Projects/other/blood`; `BLOOD_CC`
defaults to `~/.local/bin/wgpu-cc`.

```sh
./run.sh
```

The picker opens as a 720×480 layer-shell card centered on the active output.
Type in the search field; move with Up/Down; `Enter` paste, `Ctrl+Enter` copy,
`Shift+Enter` paste plain, `Ctrl+P` pin, `Delete` delete, `Esc` close. The
footer shows the last action and counters; closing prints final state on stderr.

Screenshots captured from the live Hyprland layer surface and cropped to the
720×480 card are in `screenshots/initial.png` and
`screenshots/image-preview.png`.

## What worked on Hyprland 0.57.2

- `ui.Window.open_layer(720, 480, "Procheiro", .Dark, .FloatingPanel {},
  ui.WaylandOptions { layer: .Some(.Overlay), keyboard: .Exclusive })` opened a
  real layer surface (`uses_layer_shell() == true`). `hyprctl layers -j` listed
  namespace `procheiro` on HDMI-A-2 layer 3 at `x=2840 y=495 w=720 h=480`
  (centered in the usable area below the 30 px bar). No anchors, no scrim.
- Omarchy `[menu]` tokens parsed from
  `~/.local/state/omarchy/current/theme/{colors.toml,shell.toml}` rendered the
  card: background `#1a1b26`, accent `#7aa2f7`, selected-background at 0.08
  alpha, matching the current theme. The `border` placeholder
  `hyprland.active-border-foreground` had to be resolved app-side to
  `active_border_color`/`accent`.
- 500 mock rows lived in `ui.VList` with 44 pt rows; only the visible
  `at.first..at.end` rows were declared. Up/Down moved selection and
  `VList.scroll_to` repositioned the list; row click and filter chips also
  worked.
- `Window.upload_image` on the live Wayland window returned a valid `ImageId`
  (`ok=true`); selecting the image row displayed the checker texture in the
  preview pane (confirmed in the live screenshot).
- No open/close animation: the card has no `animate`/`fade_enter`/stagger and
  renders its full first frame; no motion tokens are used.
- Keyboard mapping via `wtype` on the live layer surface:
  - `Enter` → `last=paste`, `keys=1`.
  - `Ctrl+Enter` → `last=copy-only`, because Linux Ctrl arrives as `pkg/ui`'s
    `cmd` modifier (`Mods { cmd: true }`); `Super` is `ctrl`.
  - `Shift+Enter` → `last=paste-plain`.
  - `Down` twice → `selected=2` (image row).
  - `Ctrl+P` → `last=pin`.
  - `Escape` closed the window (`cmds.quit()`), and the final state printed.
- Typing `git` with `wtype` filtered 500 → 1 row and raised `query_edits=3`.

## What broke or needs care

- **Initial focus requires an explicit post-mount focus with the full node id.**
  The picker does not focus a field on open by default. Calling `Input.Focus`
  with `ui.key("root").child("search")` silently did nothing because the field
  is inside the `searchbar` row; the correct id is
  `ui.key("root").child("searchbar").child("search")`. Typing did nothing until
  the full id was used, while window-level `View.key` bindings (Escape) still
  fired. The prototype steps/presents one frame, then sends `Input.Focus`,
  then enters `Window.run_app`. A real picker must do this after mounting the
  field and keep focus from being lost when rows/click targets change.
- **Live windowed `pixel_size()` is 0×0.** `window_display().scale` returned
  1.0 matching both outputs (`HDMI-A-1` 1920×1080, `HDMI-A-2` 2560×1440, both
  scale 1). Pixel readback/screenshot needs the offscreen render path or the
  compositor; `Window.screenshot` was not relied on here (`grim` + crop was
  used for verification). Fractional scale is not supported by this host
  package; only integer output scale.
- **Keyboard modifiers are remapped.** On Linux Ctrl is `Mods.cmd` and
  Super is `Mods.ctrl`; bindings written with `Mods.ctrl` would respond to
  Super. Global `View.key` bindings take precedence over search-field editing,
  so Up/Down/Enter/Ctrl chords work while typing; printable characters still
  reach the field.
- **Image preview is stretched.** `View.image` has no aspect-fit; the prototype
  passes a fixed 220×160 box and draws the 32×32 uploaded texture stretched.
  Real picker must decode/resample with `pkg/image` and compute fit dimensions
  off the keystroke path; upload slots are limited (256 max, 16384 px max
  dimension). Live window upload itself worked.
- **No IME and no screen reader.** Linux Wayland `pkg/ui` has text-input-v3
  compiled out, so CJK/IME search is unavailable; AT-SPI is off. Keep all state
  visible as text/glyph (not color-only); paste-query workaround is needed.
- **List details.** `VList.scroll_to` puts the selected row at the top rather
  than minimally scrolling; real picker should keep selection visible with a
  small windowed scroll, and there is no built-in selection/scrollbar widget.
  `View.scroll`/`VList` has no horizontal scroll; long text wraps or clips.
- **Theme parsing limits.** The prototype reads only the current generated
  theme path and a small subset of TOML (`[menu]` keys, alpha keys, `#rrggbb`
  colors, and `hyprland.*` placeholder resolution); it lacks full TOML
  escaping/validation and WCAG contrast fallback. Current theme rendered
  correctly.
- **Card vs full-output design.** This prototype makes the layer surface itself
  the 720×480 card (no full-output scrim). If the final design wants a dimmed
  scrim behind a centered card, the surface must be full-output with a centered
  child card and overlay hit handling; that changes layer size, input region,
  and focus behavior.
- **Mock data only.** Filtering is case-sensitive substring on mock rows;
  `pkg/fuzzy`, regex mode, real daemon IPC, previews from storage, and actions
  (paste/copy/pin/delete) are not wired. Enter/Ctrl+Enter/Shift+Enter only
  update prototype status.
