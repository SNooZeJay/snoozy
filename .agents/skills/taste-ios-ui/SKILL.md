---
name: taste-ios-ui
description: Design taste rules for Snoozy's interface: what makes a screen feel deliberate instead of AI-generated, and the specific patterns to avoid. Use when designing or reviewing any screen, splash, empty state, settings group, or animation in this app.
---

# Taste applied to Snoozy

Adapted for SwiftUI from Taste Skill 2.6 (https://www.tasteskill.dev, MIT, copyright 2026 Leonxlnx). The web scripts and browser checks do not apply to a native app; the judgment does.

## The test every screen must pass

Open the screen and answer in one sentence: what is the user doing here? If the answer needs a paragraph, the screen is doing too much.

Rank problems before fixing them. The biggest issue first, then stop. A screen with one outstanding element and correct spacing beats a screen with five decorated ones.

## Slop tells to remove on sight

These are the patterns that make an interface read as generated rather than designed:

- Section eyebrows and uppercase mono labels used as decoration, not language.
- Numbered steps ("01", "02") on screens that are not a sequence.
- Badge, pill, and glow accents that carry no meaning.
- Card trios: three equal boxes repeating one idea.
- A repeated oversized word or name filling space because the layout had nothing to say.
- Accent italics and emoji standing in for hierarchy.
- Decorative hairlines, invented glyphs, and arrows pointing at nothing.
- Motion on everything. Animation should show a change of state, not decorate a still screen.

Snoozy already bans emoji in code and commits. Extend the same ban to the interface.

## What Snoozy should feel like

- One subject per screen. On the player, the artwork is the subject; everything else supports it.
- Space is the layout. Tighten type and spacing only after the width and line breaks are right.
- Color comes from the material: artwork palette, the emerald brand accent, graphite ground. No preset purple, no neon, no gradient soup.
- Type scale comes from `SnoozyTypography` only. Weight and size carry hierarchy, not color swaps.
- Icons stay one color and one weight. If an icon needs a label to be understood, it needs a better icon.
- Copy is short, direct, and useful. No marketing voice inside the app.

## Copies of the same rule for native patterns

- Glass means depth, not shine. A surface earns glass when content scrolls under it.
- A sheet is for a task, not for a decision you could not fit. If it has one control, use an inline row.
- Settings are a list of decisions the user makes once. Put the frequent ones first, the irreversible ones last and behind a confirmation.
- Empty states name the next action ("Add songs from the Files app") instead of describing the absence ("No songs found").
- Errors say what happened, what it means, and what to do next, in that order, in one or two sentences.

## Reduced motion is a real design

Every animation needs a no-motion path that still communicates the change. The splash, the aura, and the glass transitions all fall back to a still frame. Check that fallback before shipping the motion.

## How to review a screen change here

1. Screenshot the change with `ios-ui-screenshots.yml` or compare against the existing artifact.
2. Look at the weakest part first, and compare it with one screen in the app that already works.
3. Check the 375 pt width, Dynamic Type at a large size, and dark mode.
4. Remove one element you added. If the screen still reads, leave it removed.
