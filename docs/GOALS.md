# Snoozy goals

The single source of truth for what "finished" means. Skills, the finish backlog, and every automation run read this file. If a change does not move one of these goals, it waits.

## North star

A local-first iPhone music player that plays the user's own files flawlessly, adds online streaming when the user asks for it, and never loses a playlist. It should feel like a small, opinionated Apple app rather than a collection of settings.

## Non-negotiables

1. **Library data is never lost.** Playlists, favorites, recents, and downloads survive restarts, rescans, imports, and updates. Any change to `SnoozyStore` or `PersistedAppState` carries a round-trip test.
2. **Offline is the default state, not an error state.** Downloads play with no network. A missing stream produces one calm sentence and a way forward, never a raw error string.
3. **Online is opt-in and honest.** When streaming fails, the reason is visible. No silent empty results. No background download without the user asking.
4. **Privacy holds.** No accounts, no telemetry, no analytics, no third-party SDKs. The only network calls are the catalog and lyrics lookups the user triggered.
5. **Accessibility is part of done.** 44 pt targets, Dynamic Type without clipped metadata, VoiceOver announces playback state, Reduce Motion gets a real fallback path.
6. **iOS only.** No Android, Expo, React Native, or Gradle in this repository.

## Requirements

### Playback

- Local files play gaplessly, with a 10 band equalizer, crossfade, automix, variable speed, shuffle, and repeat.
- Background audio, Lock Screen controls, Control Center, and headphone events work without dropping the queue.
- Interruptions (calls, Siri, other apps) resume only when playback was actually running.
- The queue never loses its position, and Play Next never duplicates a track.

### Library

- Scans read embedded tags, artwork, and sidecar lyrics, with filename and folder fallbacks.
- Import works from the Files app and folder picker without duplicating or reordering the library.
- Overrides (title, artist, album, artwork) stick across rescans.
- Search covers songs, albums, artists, genres, folders, playlists, and favorites.

### Online

- Search returns per-provider state so the user knows why results are missing.
- Stream resolution retries transient failures, falls back to a download, and never leaves the transport stuck in buffering.
- The stream cache stays under its limit and never prunes a pinned download.

### Interface

- One subject per screen. The player is artwork first.
- Liquid Glass on iOS 26 and later, with a material fallback below it, and a solid mode for Reduce Transparency.
- Settings read as a short list of decisions, not a wall of toggles.
- Every animation has a Reduce Motion path.

## Definition of done for v3.4.x

- [ ] `ios-tests.yml` green on the release branch, with tests added for every behavior change.
- [ ] `ios-ui-screenshots.yml` produces a screenshot set that matches the intended design.
- [ ] `ios-sideloadly-ipa.yml` publishes a working unsigned IPA to the release.
- [ ] The physical iPhone checklist in `docs/IOS_PHYSICAL_IPHONE_CHECKLIST.md` passes end to end.
- [ ] No known crash, no stuck transport state, no way for a user to lose a playlist.
- [ ] `PRODUCT.md`, `AGENTS.md`, and the skills describe the app that actually exists.
- [ ] The backlog in `docs/FINISH_PLAN.md` has no unchecked P1 or P2 item.

## Anti-goals

- Building a streaming service clone, with charts, social feeds, or recommendations.
- Accounts, subscriptions, ads, tracking, or crash telemetry that leaves the device.
- Porting to Android or resurrecting the Removed Expo and Kotlin apps.
- Rewriting working subsystems for elegance. Fix the defect, keep the architecture.
