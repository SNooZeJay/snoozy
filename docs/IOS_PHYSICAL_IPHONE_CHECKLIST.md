# Snoozy Physical iPhone Verification Checklist

Use this on a real iPhone after installing the IPA from the v3.4.1 GitHub Release. Simulator results do not count for the items below: audible output, Lock Screen, background audio, and AirPods/Headphone controls only exist on hardware.

Install: `https://github.com/SNooZeJay/snoozy/releases/download/v3.4.1/Snoozy-iOS-Sideloadly.ipa` (sideload with Sideloadly and a free Apple ID; trust the developer profile under Settings > General > VPN & Device Management).

## Streaming (Wi-Fi, sound on, ringer/silent switch noted)
- [ ] Search a song (for example "Daft Punk Get Lucky"). Results appear with artist, album, duration, artwork. A provider error, if any, is shown as text, not a spinner forever.
- [ ] Tap a result. Audio is audible within a few seconds. No "no playable stream" banner.
- [ ] Scrub mid-track: position lands where tapped, audio continues.
- [ ] Pause, wait 20 seconds, resume: resumes at the same position.
- [ ] Play a streamed (not downloaded) track for a minute: Library > Downloads stays unchanged, because playback alone never downloads. Speed/EQ settings stay as set; EQ and automix crossfade apply fully once the track is downloaded.
- [ ] Skip to next queued track and back: both start audibly.
- [ ] Start a second stream while the first is playing: first stops cleanly, second is audible, no overlap.
- [ ] Player overflow menu > Start Radio on a YouTube track: banner "Radio queued after this song", and the following tracks are similar songs that play audibly. Explicit-filter setting is respected if enabled in Settings.
- [ ] Airplane mode mid-stream: playback either continues from buffer/cache or shows a clear error; no infinite buffering spinner. Turn network back on and play again successfully.

## Browsing
- [ ] Tap an artist: header image, Top songs, Albums, Singles & EPs load.
- [ ] Videos shelf: tap a video card, audio plays (audio-only is expected; no video surface in Snoozy).
- [ ] Fans might also like: tap a related artist, their page loads.
- [ ] Tap an album: tracklist plays in order.
- [ ] Playlists shelf: tap a playlist, header and full tracklist load and play. Save to Library creates a local playlist that survives relaunch.
- [ ] Explicit-content filter on: explicit tracks are absent from search/artist/radio results.

## Offline download and cached playback
- [ ] Track menu > Download for Offline. Success banner appears; failure banner includes a reason (never silent success on a zero-byte file).
- [ ] Airplane mode: play the downloaded track. It plays from cache with no network.
- [ ] Library > Downloads lists downloaded tracks; downloaded rows show the green badge elsewhere (search, artist, album). Long-press a download, Remove Download deletes it.
- [ ] Settings > Library: Export Library produces a shareable JSON. Import Library on a fresh install restores playlists, favorites, and download records (downloaded audio re-downloads on first play).
- [ ] In Settings, switch stream quality High / Balanced / Data Saver, download another track each way: all three downloads succeed and play. (Data Saver should use a noticeably smaller format.)

## Lock Screen, background, controls
- [ ] Lock the phone during playback: audio continues.
- [ ] Lock Screen shows title, artist, artwork, elapsed/total; scrubber works.
- [ ] Lock Screen / AirPods buttons: play, pause, next, previous all work.
- [ ] Switch to another app and use Control Center: controls still work.
- [ ] Receive a call or alarm interruption: audio ducks or pauses, then resumes according to the interruption.

## Lyrics
- [ ] Open a streamed track with known lyrics: synced (timed) lyrics from YouTube Music if available.
- [ ] Open a track without provider lyrics: plain or LRCLIB lyrics appear, or a clean "no lyrics" state (no error spinner).

## Local library regression
- [ ] Import or use existing local files: they play, favorites/recents persist after relaunch.
- [ ] Playlists: add/remove tracks; folder browsing and metadata edit still work.
- [ ] EQ preset changes are audible; automix/crossfade transitions between two local tracks and between two streamed tracks.
- [ ] Appearance settings (theme/accent) still apply after relaunch.

## Record results
For each failure, note: Wi-Fi or cellular, exact on-screen message, track title, and whether sound was audible. "Built successfully" and "opened in simulator" are not evidence for any item above.
