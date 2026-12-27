---
name: snoozy-playback
description: How Snoozy plays audio: the AVAudioEngine graph, AVPlayer stream path, queue invariants, crossfade and gapless handoff, EQ, background audio, Lock Screen controls, and interruption handling. Use when editing PlaybackController, SnoozyAudioEngine, queue behavior, crossfade, equalizer, or anything that changes what the user hears.
---

# Snoozy Playback Engine

Two playback paths, one `PlaybackController` (`@MainActor`, `NSObject`, `ObservableObject`, 1984 lines in `Playback/PlaybackController.swift`).

## Local files: `SnoozyAudioEngine`

`AVAudioEngine` graph, dual node so a handoff never gaps:

`playerA` / `playerB` -> mixer -> `AVAudioUnitEQ` (10 bands, `EqualizerBands.count`) -> `AVAudioUnitVarispeed` -> Apple Peak Limiter (`kAudioUnitSubType_PeakLimiter`) -> output.

- Both nodes stay attached so the next track can be prepared while the current one plays. `hasPreparedNextTrack` means `playerB` holds a scheduled file.
- The limiter exists because a boosted EQ plus an overlapping crossfade can overshoot. Do not remove it, and do not raise preamp without checking the limiter margin.
- `AudioMeterStore` (`@unchecked Sendable`, NSLock) publishes meter readings for the artwork aura. Meters must not drive `@Published` transport properties: `positionSeconds` is deliberately unpublished so screens do not rebuild at meter rate.

## Remote streams: `AVPlayer` plus `StreamEQTap`

`AVAudioPlayerNode` does not exist in the SDK, so streamed items cannot enter the graph. Instead `StreamEQProcessor` installs an `MTAudioProcessingTap` on the item and runs the same biquad coefficients, gains, and preamp as the local graph. If you change EQ math in `EqualizerLogic`, both paths must stay in sync.

## Queue invariants

Queue math is pure and tested in `PlaybackQueueOps`:

- `playNextOrder(queue:activeIndex:trackId:)` deduplicates and relocates the track before the active index.
- `appendUnique` never duplicates a track.
- `resolvedPlaybackSession` and `PlayNextMutation` describe the result; the controller only applies it.

Never mutate `queueTracks` and `queueIndex` directly from a view. Change the ops or the controller so the invariants keep holding.

## Transitions

`AutomixLogic` decides, the engine performs:

- `maxCrossfadeSeconds` 12, `gaplessOverlapSeconds` 0.08, overlap capped at 40 percent of the shorter track, floor 0.02.
- Gapless beats the crossfade slider. A very short cue must not be swallowed whole.

## Session, interruptions, background

- `AVAudioSession` is configured for playback with background audio (`UIBackgroundModes: audio` in `project.yml`); `MPNowPlayingInfoCenter` and `MPRemoteCommandCenter` drive Lock Screen and Control Center.
- `PlaybackInterruptionState` resumes only when playback was active before the interruption and the system allows resume. `PlaybackListeningTracker` counts real progress and ignores forward seeks, so scrobbling and listening stats stay honest.
- Do not enable `allowsExternalPlayback` or change the session category casually: background audio and CarPlay-style routing depend on it.

## Verification

You cannot hear the simulator. Prove changes with `SnoozyTests` (`PlaybackQueueOpsTests`, `AutomixLogicTests`, `EqualizerLogicTests`, `PlaybackSafetyTests`, `StreamEQTapTests`) and the on-device checklist in `docs/IOS_PHYSICAL_IPHONE_CHECKLIST.md`: background playback, Lock Screen controls, headphone unplug, phone call interruption.
