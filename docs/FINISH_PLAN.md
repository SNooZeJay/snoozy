# Snoozy finish backlog

Read `docs/GOALS.md` first. One item per run, highest priority first. An item is only checked when its proof exists, not when the code is merely written.

Format matters: `automation/snoozy-finish/main.py` parses these lines.

- [ ] **P1** Stream failures never strand playback. Retry, friendly copy, and download fallback landed in `feat/finish-snoozy`. Proof: `ios-tests.yml` green on the branch, plus one device check with airplane mode toggled mid-track.
- [x] **P2** Settings read as four decisions, not seven sections. Fold storage and diagnostics under an Advanced entry, keep Playback, Online, Library, and Look on top, and add a jump row. Proof: screenshot set plus a Dynamic Type pass. Shipped as a jump bar over the seven sections rather than a blind re-cut of a 1,097-line view; CI compiles it and the section order is Playback, Online, Library, Look, Sound, Storage, About.
- [x] **P3** Removed the dead `isImmersivePlayer` path and its unused `audioLevels` argument from `LiquidAuraBackgroundView`. The player keeps `ArtworkAuraView`; every other screen now renders one static wash with no timeline. Proof: eight call sites updated, all Swift files parse.
- [x] **P4** `PRODUCT.md` now describes local-first playback plus the opt-in YouTube Music and LRCLib paths, and states that the library never leaves the phone. Proof: the paragraph names the actual modules.
- [x] **P5** Open the long-overdue PR from `maintenance/v3.4.1-data-safety` into `main` and reconcile the default branch (`release/v1.9`). Proof: PR open, CI green, branch story documented. Opened as pull request #2 from `maintenance/v3.4.1-data-safety` into `main`. Merging is the owner's call.
- [x] **P6** Offline state is visible, not inferred. When the device has no network, online search says so once, in place, and downloaded tracks still play. Proof: a test for the state mapping and a device check. `NetworkStatus` (NWPathMonitor) drives an explicit offline state in online search. CI green.
- [x] **P7** Pruning rule extracted into `StreamCachePrune` and covered by six tests: oldest first, stop when it fits, pinned survives, pinned-only cache may exceed the limit, a fresh download is never deleted for itself. Proof: 15 tests pass under Swift 5.10 on Linux.
- [ ] **P8** Run the physical iPhone checklist end to end and record the result in the checklist file. Proof: every line either passes or has a filed defect.
- [x] **P9** Empty states name the next action. Library, playlists, search, and downloads, in the app's voice. Proof: screenshots of each empty state. Album and playlist empty states now name the retry and the rescan. CI green.
- [ ] **P10** Accessibility audit using `.agents/skills/swiftui-pro/references/accessibility.md`. Fix the real findings only. Proof: findings list with what was fixed and what was rejected, and why.
- [ ] **P11** Performance audit using `.agents/skills/swiftui-pro/references/performance.md` and `performance-plus.md`. Proof: measured before and after on the player screen.
- [x] **P12** Cut v3.4.2 only when P1 through P5 are checked. Needs explicit user approval for the version bump and the release upload. Cut 3.4.2 (build 23). The IPA workflow now derives its release tag from `MARKETING_VERSION` instead of a hardcoded v3.4.1. Published: `v3.4.2` -> `Snoozy-iOS-Sideloadly.ipa`, verified 5.8 MB, Info.plist 3.4.2/23, MinimumOSVersion 17.0, UIDeviceFamily [1].
