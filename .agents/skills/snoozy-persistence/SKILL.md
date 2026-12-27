---
name: snoozy-persistence
description: Rules for Snoozy library data safety: the single JSON store, atomic writes, corrupt-file recovery, remote-track snapshots, and override merging. Use when changing PersistedAppState, adding a field, editing SnoozyStore or LibraryRepository persistence, or fixing lost playlists, favorites, or downloads.
---

# Snoozy Persistence and Data Safety

The whole app state is one file: `Application Support/snoozy-state-v1.json`, written by `Data/SnoozyStore.swift`. There is no Core Data, SQLite, or CloudKit.

## What is in `PersistedAppState`

`scannedTracks`, `playlists`, `recents`, `favoriteTrackIds`, `favoriteRemoteTracks`, `recentRemoteTracks`, `playlistRemoteTracks`, `downloadedRemoteTracks`, `trackOverrides`, `albumOverrides`, `artistOverrides`, `playHistory`, `listeningSessions`, `errorLog`, `recentSearches`, `lyricsOffsets`, the five sort modes, `preferences`, and an optional `playbackSession`.

## Why the remote-track snapshots exist

Remote (streamed) tracks have no local library entry, so an ID list cannot rebuild Favorites, Recents, playlists, or Downloads after a relaunch or rescan. The `*RemoteTracks` arrays hold full `Track` snapshots for exactly that reason. Never replace them with ID lists, and never drop a snapshot while its ID is still referenced.

## Write path

- Every mutation goes through the store, which writes with `try data.write(to: storeURL, options: .atomic)`. Partial writes must stay impossible.
- On decode failure the store quarantines the bad file as `snoozy-state-v1.corrupt-<stamp>.json` (with a numeric suffix if that name is taken) and starts from a default state. It also writes a recovery README plus a decrypt-free guide into the support directory.
- The store is `@unchecked Sendable` and is the only writer. Do not write to `snoozy-state-v1.json` from anywhere else, including tests that use a real file manager.

## Rules

- Any new field in `PersistedAppState` needs a default value in `init` so existing installs decode without migration, and it needs to be added to the memberwise init call sites.
- Do not rename existing keys. A renamed key silently drops user playlists, favorites, and download records. Add a new field and migrate inside the store instead.
- The file name carries the schema version (`v1`). Bumping it means writing a migration path for `v1`, not a fresh start.
- Never trade library data for a visual or structural change. This is a hard product rule in `PRODUCT.md`.
- After touching persistence, prove it with a store round-trip test and a rescan test. `SnoozyStoreTests.swift` and `LibraryScanTests.swift` are the models to follow.
- Anything that deletes or rewrites user files in Documents (import, move, delete) must be exercised against a fixture-built temporary directory, never the real Documents folder.
