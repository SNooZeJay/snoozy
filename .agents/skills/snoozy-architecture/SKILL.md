---
name: snoozy-architecture
description: Map of the Snoozy Swift codebase (modules, ownership, data flow, concurrency). Use before adding a feature or file, when deciding where code belongs, tracing how a track gets from disk to the speaker, or checking which object owns a piece of state.
---

# Snoozy Architecture

One app target, `ios-native/Snoozy`, roughly 26k lines of Swift in 57 files, plus 16 unit-test files and one UI-test file. No Swift packages and no external dependencies.

## Layers

| Layer | Files | Owns |
| --- | --- | --- |
| `SnoozyApp.swift` | 1 | `@main` entry, builds the repository, playback controller, and streaming service, injects them into the view tree |
| `Data/` | 8 | Models, scanning, persistence, lyrics parsing, artwork palettes |
| `Playback/` | 7 | Audio graph, queue math, crossfade, EQ, interruption handling |
| `Streaming/` | 7 | Online catalogs, YouTube Music resolution, cache, remote lyrics |
| `UI/` | 17 | Screens, components, glass surfaces, theme |
| `UI/Glass/LiquidGlassShaders.metal` | 1 | Stitchable Metal shaders for refraction |

## Data flow

1. `AudioScanner` walks the app Documents folder and produces `Track` values, with `FilenameMetadataFallback` and `FolderHierarchyMetadata` filling gaps when tags are missing.
2. `LibraryRepository` (`ObservableObject`, the single source of library truth) merges scan results, applies `TrackOverride` / `AlbumOverride` / `ArtistOverride`, and publishes derived collections, search results, and preferences.
3. `SnoozyStore` persists `PersistedAppState` as one JSON file. It is the only writer to disk.
4. `PlaybackController` (`@MainActor`, `NSObject`, `ObservableObject`) resolves the active track to a local file or a remote stream, drives `SnoozyAudioEngine`, and publishes transport state.
5. `StreamingService` (`@MainActor`, `ObservableObject`) fans search out to `MusicStreamingProvider` implementations and reports per-provider state.
6. Views read the observable objects and call controller methods. Views never touch `FileManager`, `AVAudioEngine`, or `URLSession` directly.

## Rules

- State lives in one of the three observable objects. Do not add a fourth store, a singleton, or a global mutable variable.
- Decision logic belongs in a pure enum namespace with static functions (`PlaybackQueueOps`, `LyricsEngine`, `AutomixLogic`, `EqualizerLogic`, `PlaybackSafety`, `AudioReactiveAnalyzer`). That is what the unit tests target, so keep the controller thin and the logic testable.
- The controller and the audio engine are `@MainActor`. Audio and network callbacks hop back with `Task { @MainActor [weak self] in ... }`. Do not block the main actor with file IO or network waits.
- `@unchecked Sendable` appears on `SnoozyStore`, `StreamCache`, `AudioMeterStore`, and `StreamEQProcessor`. Each one is a deliberate lock or serialization contract. Read the surrounding code before adding another.
- The large files are intentional: `PlaybackController` (1984 lines), `YouTubeMusicProvider` (1798), `LibraryScreen` (1535), `PlayerScreen` (1407), `SettingsScreen` (1097). Extend them in place rather than forking parallel types.
- Any new Swift file under `ios-native/Snoozy/` compiles automatically. New test files must be placed in `ios-native/SnoozyTests/` to join the test target.
