---
name: snoozy-testing-tdd
description: Test strategy for Snoozy: which behavior goes into a pure-logic type, XCTest naming and structure, the fixture patterns used for files and stores, and what still needs an on-device check. Use when adding or changing tests, when a change needs proof, or when deciding what is testable without a simulator.
---

# Snoozy Testing

16 unit-test files in `ios-native/SnoozyTests/` plus one UI test in `ios-native/SnoozyUITests/`. Plain `XCTest`, `@testable import Snoozy`, no Quick, no Nimble, no snapshot library.

## The seam that makes this testable

Decision logic is pure: `PlaybackQueueOps`, `LyricsEngine`, `AutomixLogic`, `EqualizerLogic`, `PlaybackSafety`, `AudioReactiveAnalyzer`, `ArtworkPaletteExtractor`, `AudioScanner` metadata fallbacks. Tests call these directly with values and assert values.

When a change is hard to test, that is the signal to move the decision into one of those types instead of adding mocks around `AVAudioEngine` or `AVPlayer`.

## Patterns in use

- Test names are sentences about behavior: `testPlayNextDeduplicatesAndRelocatesBeforeActive`, `testGaplessOverlapWinsOverCrossfade`.
- Assertions compare whole values (`XCTAssertEqual(result.queue, ["b", "c", "a", "d"])`) rather than peeking at internals.
- File and store tests build a throwaway directory with `FileManager.default.temporaryDirectory` and a fixture tree, then point `SnoozyStore(fileManager:)` or the scanner at it. Never touch the real Application Support or Documents folder in a test.
- `SnoozyUITests/ArtistFlowUITests.swift` taps through search to an artist page. It runs only in `ios-ui-screenshots.yml`, so keep it resilient to empty catalogs and offline runners.

## What each change needs

| Change | Proof |
| --- | --- |
| Queue, crossfade, EQ, lyrics, sorting, filtering | A unit test on the pure type |
| Store field, migration, corrupt file | Round-trip test in `SnoozyStoreTests` |
| Scanner, import, folder hierarchy | Fixture-directory test in `LibraryScanTests` or `LibraryEditingTests` |
| Streaming parse or cache keying | Fixture test, no network |
| View, animation, glass | Screenshot artifact plus the physical-device checklist |
| Background audio, Lock Screen, interruptions | `docs/IOS_PHYSICAL_IPHONE_CHECKLIST.md`, stated as unverified until someone runs it |

## Rules

- Red, green, refactor: write the failing assertion first for logic changes. `AGENTS.md` requires it and `.agents/anti-patterns.md` AP-17 forbids skipping it.
- Never delete or weaken a test to make CI pass. Fix the code or report the failure.
- No mocks of the audio engine, the network, or the file system. Use real types with fixtures, or move the logic somewhere pure.
- One logical concern per commit, so a test and the behavior it covers land together.
- On Linux the suite cannot run. Prove it through `ios-tests.yml` using the `snoozy-ci-verify` skill, and say plainly that you dispatched CI rather than claiming a local pass.
