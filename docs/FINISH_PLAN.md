# Snoozy finish backlog

Read `docs/GOALS.md` first. One item per run, highest priority first. An item is only checked when its proof exists, not when the code is merely written.

Format matters: `automation/snoozy-finish/main.py` parses these lines.

- [ ] **P1** Stream failures never strand playback. Retry, friendly copy, and download fallback landed in `feat/finish-snoozy`. Proof: `ios-tests.yml` green on the branch, plus one device check with airplane mode toggled mid-track.
- [ ] **P2** Settings read as four decisions, not seven sections. Fold storage and diagnostics under an Advanced entry, keep Playback, Online, Library, and Look on top, and add a jump row. Proof: screenshot set plus a Dynamic Type pass.
- [ ] **P3** Resolve the dead `isImmersivePlayer` path in `LiquidAuraBackgroundView`. Either wire the immersive player to it or delete the branch. Proof: the aura still reacts on the player screen, and no 60 fps timeline runs when it should not.
- [ ] **P4** `PRODUCT.md` says the app has no streaming backend, but `Streaming/` streams YouTube Music and fetches LRCLib lyrics. Correct the document to local-first with opt-in online. Proof: a reader can tell what the app does from that file alone.
- [ ] **P5** Open the long-overdue PR from `maintenance/v3.4.1-data-safety` into `main` and reconcile the default branch (`release/v1.9`). Proof: PR open, CI green, branch story documented.
- [ ] **P6** Offline state is visible, not inferred. When the device has no network, online search says so once, in place, and downloaded tracks still play. Proof: a test for the state mapping and a device check.
- [ ] **P7** Cache pruning never deletes a pinned download. Proof: a unit test that fills the cache past its limit with a pinned track present.
- [ ] **P8** Run the physical iPhone checklist end to end and record the result in the checklist file. Proof: every line either passes or has a filed defect.
- [ ] **P9** Empty states name the next action. Library, playlists, search, and downloads, in the app's voice. Proof: screenshots of each empty state.
- [ ] **P10** Accessibility audit using `.agents/skills/swiftui-pro/references/accessibility.md`. Fix the real findings only. Proof: findings list with what was fixed and what was rejected, and why.
- [ ] **P11** Performance audit using `.agents/skills/swiftui-pro/references/performance.md` and `performance-plus.md`. Proof: measured before and after on the player screen.
- [ ] **P12** Cut v3.4.2 only when P1 through P5 are checked. Needs explicit user approval for the version bump and the release upload.
