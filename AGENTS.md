## Agent skills

### Issue tracker

Linear for issues and specs; GitHub for pull requests. Load the `rata` skill for Linear operations. See `docs/agents/issue-tracker.md`.

### Triage labels

Default template labels and colors for triage and wayfinder. See `docs/agents/triage-labels.md`.

## Windowless UI previews

Do not open the picker on the live Hyprland session for visual inspection.

- `./procheiro/harness/render_ui_gallery.sh` (or `./procheiro/verify.sh gallery -o DIR`) renders every capture in `procheiro/picker/gallery_manifest.tsv` (25 baseline, responsive, Shortcuts, and Scale2x states at requested logical sizes/scales) to PNGs with no compositor or visible window. Gallery tests and build/verify front doors read the manifest count and verify physical pixel sizes.
- `./procheiro/harness/headless_picker_preview.sh -o bin/picker-preview.png [--size WxH | --width W --height H] [--type TEXT] [--key KEY]` captures the real picker with fake fixtures inside an isolated headless Sway compositor; a requested logical size sizes the headless output and capture crop.

The picker supports `PROCHEIRO_PICKER_SIZE=WxH` (invalid falls back to the 720×480 seed; unset default clamps to the output frame minus 32 pt), `PROCHEIRO_PICKER_MOTION=full|reduced|instant` (default `full`), and `PROCHEIRO_PICKER_TRACE=1` (font set, motion mode, logical/physical size, theme, contrast/rendered pairs). Both preview paths write PNGs and leave the live clipboard, daemon, and configuration untouched. Visual inspection stays windowless. `./procheiro/verify.sh` defaults to safe checks; `./procheiro/verify.sh live`, `./procheiro/verify.sh acceptance`, `scripts/acceptance.sh`, and the live smoke harnesses intentionally open a visible layer on Hyprland and take keyboard focus. Enter the Nix dev shell with `nix develop` for the pinned Blood toolchain and headless tools.
