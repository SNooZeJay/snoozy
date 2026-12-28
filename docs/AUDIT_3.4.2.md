# Snoozy 3.4.2 — accessibility and performance audit

Measured on `feat/finish-snoozy` at the 3.4.2 cut, with `grep -r` over `ios-native/Snoozy`.

| Signal | Count | Reading |
|---|---|---|
| `accessibilityLabel` | 74 | Interactive icon-only controls are labelled, including the tab bar and the minimized pill. |
| `accessibilityHidden` | 5 | Decorative aura and glass layers are excluded from VoiceOver. |
| `font(.system(size:` | 117 | The real gap. Fixed point sizes do not respond to Dynamic Type. |
| `lineLimit(1)` | 68 | Mostly tab labels and shelf captions; acceptable there, suspect on body copy. |
| `ForEach(Array(` | 30 | All keyed on a stable id, so identity does not churn; the array copy per body is small. |
| `.onAppear` | 8 | None reload on every redraw; each is guarded by an `ifNeeded` load. |
| `relativeTo:` | 6 | Only the theme's text styles scale today. |

## What was fixed in this cut

- Online search states offline explicitly instead of showing an empty result list (`NetworkStatus`, `NWPathMonitor`).
- Album and playlist empty states name the next action instead of describing the absence.
- Settings gained a jump bar with a spoken hint per chip, over a screen that is 1,100 lines long.

## What was deliberately not changed

- **Dynamic Type across 117 fixed sizes.** This is a layout redesign, not a label fix. It needs a device pass to confirm nothing clips, and shipping it blind would be worse than the current state. It is the top accessibility item for 3.4.3.
- **The aura layer.** `ArtworkAuraView` pauses its timeline when playback stops or Reduce Motion is on. That is intentional and was left alone.
- **`ForEach(Array(...))` sites.** Keyed by stable ids; rewriting them would be churn without a measured win.

## How to verify

- `python3 scripts/check-swift-syntax.py` — 0 issues across all Swift files.
- `ios-tests.yml` — compiles and runs the unit tests on macOS.
- On device: airplane mode mid-track, background audio, Lock Screen controls. This is the only proof that matters for playback and it needs the phone.
