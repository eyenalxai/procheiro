## Agent skills

### Issue tracker

Linear for issues and specs; GitHub for pull requests. Load the `rata` skill for Linear operations. See `docs/agents/issue-tracker.md`.

### Triage labels

Default template labels and colors for triage and wayfinder. See `docs/agents/triage-labels.md`.

## Windowless UI previews

Do not open the picker on the live Hyprland session for visual inspection.

- `procheiro-dev gallery [-o DIR]` renders every capture in `procheiro/picker/gallery_manifest.tsv` (25 baseline, responsive, Shortcuts, and Scale2x states at requested logical sizes/scales) to PNGs with no compositor or visible window. Gallery tests and the developer tool read the manifest count and verify physical pixel sizes.
- `procheiro-dev preview [-o OUT] [--size WxH | --width W --height H] [--type TEXT] [--key KEY]` captures the real picker with fake fixtures inside an isolated headless Sway compositor; a requested logical size sizes the headless output and capture crop.

The picker supports `PROCHEIRO_PICKER_SIZE=WxH` (invalid falls back to the 720×480 seed; unset default clamps to the output frame minus 32 pt), `PROCHEIRO_PICKER_MOTION=full|reduced|instant` (default `full`), and `PROCHEIRO_PICKER_TRACE=1` (font set, motion mode, logical/physical size, theme, contrast/rendered pairs). Both preview paths write PNGs and leave the live clipboard, daemon, and configuration untouched. Visual inspection stays windowless. `procheiro-dev check` runs the safe checks; `procheiro-dev live`, `live-picker-daemon-smoke`, and `acceptance` open a visible layer on Hyprland and take keyboard focus; `live-daemon-smoke` opens no layer but uses and clears the real clipboard, while `live-picker-daemon-smoke` and `acceptance` also clear and restore the real clipboard; `live-hyprland-smoke` only reads the host selection for comparison. Enter the Nix dev shell with `nix develop` for the pinned Blood toolchain and headless tools.
