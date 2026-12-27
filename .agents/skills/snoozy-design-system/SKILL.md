---
name: snoozy-design-system
description: Snoozy visual system: theme colors and typography, Liquid Glass surfaces and Metal shaders, glass and motion modes, responsive layout, and the PRODUCT.md UX constraints. Use when changing any screen, adding a view, touching SnoozyTheme, LiquidGlassSurface, or the Metal shaders, or when a UI change must stay consistent and accessible.
---

# Snoozy Design System

Source of truth for intent: `PRODUCT.md`. Implementation: `UI/Theme/SnoozyTheme.swift` (428 lines), `UI/Glass/LiquidGlassSurface.swift` (759) plus `LiquidGlassShaders.metal`, and the screens under `UI/Screens/`.

## Tokens

- `SnoozyThemeColors` with `resolve(...)` derives the palette from the artwork when the user picks the dynamic palette, otherwise from `PaletteSeed` (emerald, cyan, violet, rose, amber).
- `SnoozyTypography` is the only place fonts are chosen: `display`, `title`, `headline`, `body`, `footnote`, `caption`. They wrap bundled Bricolage Grotesque and Atkinson Hyperlegible, registered by `SnoozyFontRegistrar`. Never construct a raw `Font.system` in a screen.
- `SnoozyFormat` handles clocks, durations, and count labels. Use it instead of formatting inline.
- `SnoozyResponsiveLayout` (plus the `EnvironmentValues` key) carries compact-versus-regular layout decisions. The design targets a 375 pt wide iPhone first.

## Glass

- `SnoozyGlassEffectContainer`, `LiquidGlassModifier`, `LiquidGlassButton`, `LiquidGlassIconButton`, `LiquidGlassThumblessSlider`, `LiquidAuraBackgroundView`, `ArtworkAuraView`.
- `GlassMode` has three cases: `liquidGlass` (native `glassEffect` on iOS 26 and later), `frosted` (material), `reduceTransparency`. Every glass surface must honor the mode and fall back to a material below iOS 26. A `#available(iOS 26.0, *)` branch with no fallback is a bug.
- `MotionMode` (`full`, `reduced`) gates aura, shimmer, and bounce animations. Respect the system Reduce Motion setting as well.
- The aura reacts to `AudioReactiveLevels` from `AudioMeterStore`, so it is playback state, not decoration. Keep it off when motion is reduced or battery-saver conditions apply.

## Product rules that outrank taste

- One-thumb first: primary actions sit low and stay large. 44 pt minimum touch targets.
- Body text contrast at least 4.5:1; Dynamic Type must wrap instead of truncating critical metadata. `SnoozyMarqueeText` is for titles where truncation would lose meaning, not for body copy.
- Never trade existing library data for a visual change.
- Voice is short, direct, and useful. No emoji anywhere in code, comments, or commits.
- Playback state must be announced to screen readers; haptics stay optional.

## Working rules

- Screens are big by design (`LibraryScreen` 1535 lines, `PlayerScreen` 1407, `SettingsScreen` 1097, `DetailScreens` 1471). Extend the existing screen file; do not create a parallel view with a similar name.
- Reusable pieces go to `UI/Components/`; tokens go to `UI/Theme/`; anything with a shader goes through `LiquidGlassSurface`.
- Verify visually with the `ios-ui-screenshots.yml` artifact (`ios-native/screenshots/01-home.png`) rather than guessing. For on-device checks use `docs/IOS_PHYSICAL_IPHONE_CHECKLIST.md`.
