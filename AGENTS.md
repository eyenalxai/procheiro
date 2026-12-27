## Agent skills

### Issue tracker

Linear for issues and specs; GitHub for pull requests. Load the `rata` skill for Linear operations. See `docs/agents/issue-tracker.md`.

### Triage labels

Default template labels and colors for triage and wayfinder. See `docs/agents/triage-labels.md`.

## Windowless UI previews

Do not open the picker on the live Hyprland session for visual inspection.

- `./procheiro/harness/render_ui_gallery.sh` renders picker states to `bin/ui-gallery/*.png` with no compositor or window.
- `./procheiro/harness/headless_picker_preview.sh -o bin/picker-preview.png [--type TEXT] [--key KEY]` captures the real picker with fake fixtures inside an isolated headless Sway compositor.

Both write PNGs and leave the live clipboard and configuration untouched. `./procheiro/verify.sh` defaults to safe checks; `./procheiro/verify.sh live`, `./procheiro/verify.sh acceptance`, `scripts/acceptance.sh`, and the live smoke harnesses intentionally open a visible layer on Hyprland and take keyboard focus. Enter the Nix dev shell with `nix develop` for the pinned Blood toolchain and headless tools.
